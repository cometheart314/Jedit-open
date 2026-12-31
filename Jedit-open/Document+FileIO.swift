//
//  Document+FileIO.swift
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
import UniformTypeIdentifiers
import os

extension Document {

    // MARK: - Reading and Writing

    // RTFDファイルパッケージの読み込みをサポート
    override nonisolated func read(from fileWrapper: FileWrapper, ofType typeName: String) throws {
        // RTFDとして読み込むかどうかを判定
        // 1. typeNameがcom.apple.rtfdの場合
        // 2. ディレクトリパッケージでTXT.rtfを含む場合（RTFD構造）
        let isRTFD = typeName == "com.apple.rtfd" || isRTFDPackage(fileWrapper)

        if isRTFD && fileWrapper.isDirectory {
            // RTFDはFileWrapperから直接読み込む
            var documentAttributes: NSDictionary?
            // 割合で指定した表の幅を、読む前に直す (RTFPercentWidth)
            let (correctedWrapper, percentWidths) = RTFPercentWidth.correcting(inRTFD: fileWrapper)
            guard let attributedString = NSAttributedString(rtfdFileWrapper: correctedWrapper, documentAttributes: &documentAttributes) else {
                throw NSError(domain: NSOSStatusErrorDomain, code: unimpErr, userInfo: [
                    NSLocalizedDescriptionKey: "Could not read RTFD document"
                ])
            }

            // bounds メタデータを読み込む
            var boundsInfoList: [AttachmentBoundsInfo] = []
            if let fileWrappers = fileWrapper.fileWrappers,
               let metadataWrapper = fileWrappers[".attachment_bounds.json"],
               let metadataData = metadataWrapper.regularFileContents {
                boundsInfoList = (try? JSONDecoder().decode([AttachmentBoundsInfo].self, from: metadataData)) ?? []
            }

            // エイリアスアタッチメントのセキュリティスコープ付きブックマークを復元
            let restoredURLs = Self.restoreAttachmentBookmarks(from: fileWrapper)

            MainActor.assumeIsolated {
                self.documentType = .rtfd
                self.rtfPercentWidths = percentWidths
                self.textStorage.setAttributedString(attributedString)

                // セキュリティスコープ付きURLを保持
                self.securityScopedAttachmentURLs = restoredURLs

                // bounds情報を適用
                if !boundsInfoList.isEmpty {
                    self.applyAttachmentBoundsMetadata(boundsInfoList)
                }

                // すべての画像アタッチメントを ResizableImageAttachmentCell に変換
                // （デフォルト NSTextAttachmentCell のグレー枠を防止）
                self.convertAllImageAttachmentsToResizableCell()

                // Document attributes から properties を取得して反映
                if let attrs = documentAttributes as? [NSAttributedString.DocumentAttributeKey: Any] {
                    self.applyDocumentAttributesToProperties(attrs)
                }

                NotificationCenter.default.post(name: Document.documentTypeDidChangeNotification, object: self)
            }
        } else {
            // その他のファイルタイプは通常のread(from:ofType:)に委譲
            if let data = fileWrapper.regularFileContents {
                try read(from: data, ofType: typeName)
            } else {
                throw NSError(domain: NSOSStatusErrorDomain, code: unimpErr, userInfo: [
                    NSLocalizedDescriptionKey: "Could not read file contents"
                ])
            }
        }
    }

    /// FileWrapperがRTFDパッケージ構造かどうかを判定
    nonisolated func isRTFDPackage(_ fileWrapper: FileWrapper) -> Bool {
        guard fileWrapper.isDirectory,
              let fileWrappers = fileWrapper.fileWrappers else {
            return false
        }
        // RTFDパッケージは必ずTXT.rtfを含む
        return fileWrappers["TXT.rtf"] != nil
    }

    /// RTFD パッケージの FileWrapper を作成する。
    /// アクセスできないシンボリックリンク（サンドボックス外を指すリンク等）をスキップし、
    /// 読み込み可能なファイルのみで FileWrapper を構築する。
    nonisolated static func createRTFDFileWrapperSkippingInaccessibleSymlinks(from url: URL) throws -> FileWrapper {
        let fm = FileManager.default
        let directoryWrapper = FileWrapper(directoryWithFileWrappers: [:])

        guard let contents = try? fm.contentsOfDirectory(at: url, includingPropertiesForKeys: [.isSymbolicLinkKey, .isRegularFileKey, .isDirectoryKey]) else {
            throw NSError(domain: NSOSStatusErrorDomain, code: unimpErr, userInfo: [
                NSLocalizedDescriptionKey: "Could not read RTFD directory contents"
            ])
        }

        for itemURL in contents {
            let resourceValues = try? itemURL.resourceValues(forKeys: [.isSymbolicLinkKey, .isRegularFileKey, .isDirectoryKey])
            let isSymlink = resourceValues?.isSymbolicLink ?? false

            if isSymlink {
                // シンボリックリンク: リンク先にアクセスできるか確認
                let destination = itemURL.resolvingSymlinksInPath()
                if fm.isReadableFile(atPath: destination.path) {
                    // アクセス可能ならリンク先の内容で通常のファイルとして追加
                    if let data = try? Data(contentsOf: destination) {
                        let childWrapper = FileWrapper(regularFileWithContents: data)
                        childWrapper.preferredFilename = itemURL.lastPathComponent
                        directoryWrapper.addFileWrapper(childWrapper)
                    }
                }
                // アクセスできない場合はスキップ
            } else if resourceValues?.isDirectory ?? false {
                // サブディレクトリ: 再帰的に FileWrapper を作成
                if let childWrapper = try? FileWrapper(url: itemURL, options: .immediate) {
                    childWrapper.preferredFilename = itemURL.lastPathComponent
                    directoryWrapper.addFileWrapper(childWrapper)
                }
            } else {
                // 通常ファイル
                if let data = try? Data(contentsOf: itemURL) {
                    let childWrapper = FileWrapper(regularFileWithContents: data)
                    childWrapper.preferredFilename = itemURL.lastPathComponent
                    directoryWrapper.addFileWrapper(childWrapper)
                }
            }
        }

        return directoryWrapper
    }

    // RTFDファイルパッケージの書き込みをサポート
    override func fileWrapper(ofType typeName: String) throws -> FileWrapper {
        // RTFDとして保存するかどうかを判定
        // 1. typeNameがcom.apple.rtfdの場合
        // 2. documentTypeが.rtfdの場合（拡張子が.rtfdでないRTFDパッケージを読み込んだ場合）
        let shouldSaveAsRTFD = typeName == "com.apple.rtfd" || documentType == .rtfd

        if shouldSaveAsRTFD {
            // RTFDはFileWrapperとして書き出す
            // Document properties を document attributes に設定
            var documentAttributes: [NSAttributedString.DocumentAttributeKey: Any] = [:]
            if let properties = presetData?.properties {
                if !properties.author.isEmpty {
                    documentAttributes[.author] = properties.author
                }
                if !properties.company.isEmpty {
                    documentAttributes[.company] = properties.company
                }
                if !properties.copyright.isEmpty {
                    documentAttributes[.copyright] = properties.copyright
                }
                if !properties.title.isEmpty {
                    documentAttributes[.title] = properties.title
                }
                if !properties.subject.isEmpty {
                    documentAttributes[.subject] = properties.subject
                }
                if !properties.keywords.isEmpty {
                    let keywordsArray = properties.keywords.components(separatedBy: ",").map { $0.trimmingCharacters(in: .whitespaces) }
                    documentAttributes[.keywords] = keywordsArray
                }
                if !properties.comment.isEmpty {
                    documentAttributes[.comment] = properties.comment
                }
            }

            // ビュー・ページ設定を document attributes に設定
            setViewAndPageLayoutDocumentAttributes(&documentAttributes)

            // 書き出し用の加工はすべてクローンに対して行う (makeStorageForSave 参照)
            let storageForSave = makeStorageForSave()
            let saveRange = NSRange(location: 0, length: storageForSave.length)
            guard let writtenWrapper = storageForSave.rtfdFileWrapper(from: saveRange, documentAttributes: documentAttributes) else {
                throw NSError(domain: NSOSStatusErrorDomain, code: unimpErr, userInfo: [
                    NSLocalizedDescriptionKey: "Could not create RTFD file wrapper"
                ])
            }
            // 割合で指定した表の幅を、読み込んだときの値に戻す (RTFPercentWidth)
            let fileWrapper = RTFPercentWidth.restoring(inRTFD: writtenWrapper, originals: rtfPercentWidths)

            // 画像のbounds情報をメタデータとして保存
            let boundsMetadata = collectAttachmentBoundsMetadata()
            if !boundsMetadata.isEmpty {
                if let metadataData = try? JSONEncoder().encode(boundsMetadata) {
                    let metadataWrapper = FileWrapper(regularFileWithContents: metadataData)
                    metadataWrapper.preferredFilename = ".attachment_bounds.json"
                    fileWrapper.addFileWrapper(metadataWrapper)
                }
            }

            // エイリアスアタッチメントのセキュリティスコープ付きブックマークを保存
            saveAttachmentBookmarks(to: fileWrapper)

            return fileWrapper
        } else {
            // その他のファイルタイプは通常のdata(ofType:)を使用
            let data = try data(ofType: typeName)
            return FileWrapper(regularFileWithContents: data)
        }
    }

    // MARK: - Attachment Security-Scoped Bookmarks

    /// RTFD パッケージ内のエイリアス（シンボリックリンク）FileWrapper のセキュリティスコープ付き
    /// ブックマークを .attachment_bookmarks.json として保存する
    func saveAttachmentBookmarks(to fileWrapper: FileWrapper) {
        guard let childWrappers = fileWrapper.fileWrappers else { return }

        var bookmarkEntries: [[String: String]] = []

        for (name, child) in childWrappers {
            // シンボリックリンク FileWrapper のリンク先URLに対してブックマークを作成
            if child.isSymbolicLink, let destURL = child.symbolicLinkDestinationURL {
                do {
                    let bookmarkData = try destURL.bookmarkData(
                        options: [.withSecurityScope],
                        includingResourceValuesForKeys: nil,
                        relativeTo: nil
                    )
                    bookmarkEntries.append([
                        "filename": name,
                        "bookmark": bookmarkData.base64EncodedString()
                    ])
                } catch {
                    // ブックマーク作成失敗は無視（コピーされたファイルには不要）
                }
            }
        }

        guard !bookmarkEntries.isEmpty else { return }

        if let data = try? JSONSerialization.data(withJSONObject: bookmarkEntries, options: [.prettyPrinted]) {
            // 既存のブックマークメタデータがあれば削除
            if let existing = fileWrapper.fileWrappers?[".attachment_bookmarks.json"] {
                fileWrapper.removeFileWrapper(existing)
            }
            let bookmarkWrapper = FileWrapper(regularFileWithContents: data)
            bookmarkWrapper.preferredFilename = ".attachment_bookmarks.json"
            fileWrapper.addFileWrapper(bookmarkWrapper)
        }
    }

    /// RTFD パッケージから .attachment_bookmarks.json を読み込み、
    /// セキュリティスコープ付きリソースのアクセスを開始する
    /// - Returns: アクセス中のセキュリティスコープ付きURL
    nonisolated static func restoreAttachmentBookmarks(from fileWrapper: FileWrapper) -> [URL] {
        guard let fileWrappers = fileWrapper.fileWrappers,
              let bookmarkWrapper = fileWrappers[".attachment_bookmarks.json"],
              let data = bookmarkWrapper.regularFileContents,
              let entries = try? JSONSerialization.jsonObject(with: data) as? [[String: String]] else {
            return []
        }

        var accessedURLs: [URL] = []

        for entry in entries {
            guard let base64 = entry["bookmark"],
                  let bookmarkData = Data(base64Encoded: base64) else {
                continue
            }

            var isStale = false
            if let url = try? URL(
                resolvingBookmarkData: bookmarkData,
                options: [.withSecurityScope],
                relativeTo: nil,
                bookmarkDataIsStale: &isStale
            ) {
                if url.startAccessingSecurityScopedResource() {
                    accessedURLs.append(url)
                }
            }
        }

        return accessedURLs
    }

    // MARK: - Storage for Save

    /// RTF/RTFD 書き出し用の attributed string を作る。
    ///
    /// 重要: 書き出しのための加工で「表示中の textStorage」を絶対に触らないこと。
    /// 以前はリストマーカーの正規化とアンカー→リンク変換を生の textStorage に対して
    /// 行い、書き出し後に元へ戻していた。属性の変更は layoutManager に伝わるため、
    /// 横書き (= 非連続レイアウト) ではキャレットより前のレイアウトが破棄されて推定値に
    /// 戻り、保存のたびに表示が書類の前方へ飛んでいた (実測: リスト段落を含む書類で
    /// キャレット位置が 344pt 上へ移動。書類が大きいほどずれが大きく、全文がレイアウト
    /// 済みになる小さな書類では起きないため「一定の文字数を超えると発生する」ように見える)。
    /// クローンには layoutManager が付いていないので、何をしても表示は動かない。
    func makeStorageForSave() -> NSMutableAttributedString {
        let storageForSave = NSMutableAttributedString(attributedString: textStorage)

        // リスト行のマーカー属性を正規化 (RTF エンコード前に必要)
        normalizeListMarkerAttributes(in: storageForSave)

        // アンカー属性をリンク属性に変換 (RTF にはカスタム属性が保存されないため)
        convertAnchorsToLinksForSave(in: storageForSave)

        #if JEDIT_PRO
        // ルビ・傍点属性を青空文庫記法に展開する。
        // 順序: 傍点 → ルビ (ルビの《》が対象と傍点注記の間に正しく入る)
        AozoraBoutenParser.embedAnnotationsAsAozora(in: storageForSave)
        AozoraRubyParser.embedAnnotationsAsAozora(in: storageForSave)
        #endif

        return storageForSave
    }

    // MARK: - List Marker Attribute Normalization

    /// RTF/RTFD 保存前にリスト行のマーカー属性を正規化する
    ///
    /// NSTextView がリスト行を管理する際、テキストストレージには `\t•\t` のようなマーカー文字が含まれる。
    /// ユーザーがマーカーの途中から属性（色、字消し線など）を変更すると、マーカー部分に部分的に属性が
    /// 適用された状態になる。RTF 保存時に `\t•\t` は `{\listtext}` としてエンコードされるが、
    /// マーカー部分に部分的にかかった属性は RTF フォーマットでは正しく表現できず、再読み込み時に
    /// マーカー文字が除去される際に属性情報が失われる。
    ///
    /// この問題を回避するため、保存前にマーカー部分 (`\t•\t`) の属性をマーカー直後のテキストの
    /// 属性に統一する。
    ///
    /// - Important: 表示中の textStorage ではなく、必ず書き出し用のクローンを渡すこと
    ///   (理由は makeStorageForSave() のコメント参照)。
    func normalizeListMarkerAttributes(in textStorage: NSMutableAttributedString) {
        guard textStorage.length > 0 else { return }

        let nsString = textStorage.string as NSString
        var paragraphStart = 0

        textStorage.beginEditing()
        while paragraphStart < textStorage.length {
            let paragraphRange = nsString.paragraphRange(for: NSRange(location: paragraphStart, length: 0))

            // リスト属性を持つ段落のみ処理
            if let style = textStorage.attribute(.paragraphStyle, at: paragraphStart, effectiveRange: nil) as? NSParagraphStyle,
               !style.textLists.isEmpty {

                // 段落の先頭に \t + (任意の文字) + \t のマーカーパターンがあるか確認
                let lineText = nsString.substring(with: paragraphRange)
                if lineText.hasPrefix("\t"),
                   lineText.count >= 3 {
                    // 2番目の \t を探してマーカー範囲を決定
                    if let secondTabIndex = lineText.index(lineText.startIndex, offsetBy: 1, limitedBy: lineText.endIndex),
                       let markerEnd = lineText[secondTabIndex...].firstIndex(of: "\t") {
                        let markerLength = lineText.distance(from: lineText.startIndex, to: lineText.index(after: markerEnd))
                        let textStart = paragraphRange.location + markerLength

                        // マーカー後にテキストがある場合のみ処理
                        if textStart < NSMaxRange(paragraphRange) {
                            let markerRange = NSRange(location: paragraphRange.location, length: markerLength)
                            var textAttrs = textStorage.attributes(at: textStart, effectiveRange: nil)
                            #if JEDIT_PRO
                            // 本文先頭にルビ・傍点が付いている場合、それをリストマーカー
                            // (\t•\t) へコピーするとマーカーにもルビが描かれ、保存時には
                            // マーカーを囲む《》記法まで書き出されてしまう。
                            textAttrs.removeValue(forKey: AozoraRubyParser.rubyAnnotationKey)
                            textAttrs.removeValue(forKey: AozoraBoutenParser.boutenAttributeKey)
                            textAttrs.removeValue(forKey: AozoraBoutenParser.boutenLeftAttributeKey)
                            #endif
                            textStorage.setAttributes(textAttrs, range: markerRange)
                        }
                    }
                }
            }

            paragraphStart = NSMaxRange(paragraphRange)
        }
        textStorage.endEditing()
    }

    // MARK: - Attachment Bounds Metadata

    /// 画像attachmentのbounds情報を収集
    /// 各エントリには文書内の全添付における「出現順インデックス」(order) を付与する。
    /// 復元時はこの order を主キーに照合するため、ファイル名の採番ズレに依存しない。
    func collectAttachmentBoundsMetadata() -> [AttachmentBoundsInfo] {
        var boundsInfoList: [AttachmentBoundsInfo] = []
        var attachmentIndex = 0

        textStorage.enumerateAttribute(.attachment, in: NSRange(location: 0, length: textStorage.length)) { value, range, _ in
            guard let attachment = value as? NSTextAttachment else { return }
            // 出現順インデックスは全添付を通し番号で数える（bounds 未設定でも消費する）。
            let order = attachmentIndex
            attachmentIndex += 1

            // boundsが設定されている場合のみ保存
            if attachment.bounds.size.width > 0 && attachment.bounds.size.height > 0 {
                // ファイル名を取得（旧フォーマット互換のフォールバック用に保持）
                let filename = attachment.fileWrapper?.preferredFilename ?? "unknown_\(range.location)"
                let info = AttachmentBoundsInfo(
                    location: range.location,
                    filename: filename,
                    width: attachment.bounds.size.width,
                    height: attachment.bounds.size.height,
                    order: order
                )
                boundsInfoList.append(info)
            }
        }

        return boundsInfoList
    }

    /// すべての画像アタッチメントのセルを ResizableImageAttachmentCell に変換する
    /// macOS デフォルトの NSTextAttachmentCell はグレー枠を描画するため、
    /// RTFD 読み込み後に呼び出してグレー枠を防止する
    func convertAllImageAttachmentsToResizableCell() {
        var replacements: [(range: NSRange, attachment: NSTextAttachment)] = []

        textStorage.enumerateAttribute(.attachment, in: NSRange(location: 0, length: textStorage.length)) { value, range, _ in
            guard let attachment = value as? NSTextAttachment else { return }
            // すでに ResizableImageAttachmentCell の場合はスキップ
            if attachment.attachmentCell is ResizableImageAttachmentCell { return }
            // 画像データを持つアタッチメントのみ対象
            // （シンボリックリンク型 FileWrapper では regularFileContents が例外をスローするためチェック）
            guard let fileWrapper = attachment.fileWrapper,
                  fileWrapper.isRegularFile,
                  let data = fileWrapper.regularFileContents,
                  let image = NSImage(data: data) else { return }
            // ファイル拡張子で画像かどうかを判定
            let imageExtensions = ["png", "jpg", "jpeg", "gif", "tiff", "tif", "bmp", "webp", "heic", "heif", "ico", "svg"]
            if let filename = fileWrapper.preferredFilename,
               let ext = filename.components(separatedBy: ".").last?.lowercased(),
               !imageExtensions.contains(ext) {
                return
            }
            replacements.append((range: range, attachment: attachment))
        }

        guard !replacements.isEmpty else { return }

        // 後ろから置き換え（位置ずれ防止）
        let sorted = replacements.sorted { $0.range.location > $1.range.location }

        textStorage.beginEditing()
        for item in sorted {
            let newAttachment = NSTextAttachment()
            newAttachment.fileWrapper = item.attachment.fileWrapper
            newAttachment.bounds = item.attachment.bounds

            if let fw = item.attachment.fileWrapper, fw.isRegularFile,
               let data = fw.regularFileContents,
               let image = NSImage(data: data) {
                let displaySize = item.attachment.bounds.size.width > 0 ? item.attachment.bounds.size : image.size
                let cell = ResizableImageAttachmentCell(image: image, displaySize: displaySize)
                newAttachment.attachmentCell = cell
            }

            // 元の属性（段落スタイル等）を保持してアタッチメントのみ置き換える
            let originalAttrs = textStorage.attributes(at: UInt(item.range.location), effectiveRange: nil) as? [NSAttributedString.Key: Any] ?? [:]
            var newAttrs = originalAttrs
            newAttrs[NSAttributedString.Key.attachment] = newAttachment
            let attachmentString = NSAttributedString(string: "\u{FFFC}", attributes: newAttrs)
            textStorage.replaceCharacters(in: item.range, with: attachmentString)
        }
        textStorage.endEditing()
    }

    /// 画像attachmentにbounds情報を適用
    func applyAttachmentBoundsMetadata(_ boundsInfoList: [AttachmentBoundsInfo]) {
        // attachmentを置き換えてboundsを適用する
        // 単にboundsを設定するだけでは表示に反映されないため、attachmentごと置き換える
        guard !boundsInfoList.isEmpty else { return }

        var replacements: [(range: NSRange, attachment: NSTextAttachment, bounds: CGRect)] = []

        // 主経路: 出現順 (order) による照合。ファイル名はシリアライズで採番し直される
        // ため identity として不安定だが、出現順は不変量なので取り違えが起きない。
        var orderToInfo: [Int: AttachmentBoundsInfo] = [:]
        for info in boundsInfoList where info.order != nil {
            orderToInfo[info.order!] = info
        }

        var attachmentIndex = 0
        textStorage.enumerateAttribute(.attachment, in: NSRange(location: 0, length: textStorage.length)) { value, range, _ in
            guard let attachment = value as? NSTextAttachment else { return }
            let order = attachmentIndex
            attachmentIndex += 1
            if let info = orderToInfo[order] {
                let newBounds = CGRect(x: 0, y: 0, width: info.width, height: info.height)
                replacements.append((range: range, attachment: attachment, bounds: newBounds))
            }
        }

        // フォールバック: 旧フォーマット (order 無し) のエントリのみ、ファイル名＋位置で照合。
        // ファイル名照合は使用済みエントリを消費して「単射」にし、複数の添付が同じ
        // サイズへ割り当たる取り違えを防ぐ。
        var legacyInfos = boundsInfoList.filter { $0.order == nil }
        if !legacyInfos.isEmpty {
            // ファイル名照合（前から消費）
            textStorage.enumerateAttribute(.attachment, in: NSRange(location: 0, length: textStorage.length)) { value, range, _ in
                guard let attachment = value as? NSTextAttachment,
                      !replacements.contains(where: { $0.range.location == range.location }),
                      let filename = attachment.fileWrapper?.preferredFilename else { return }
                if let i = legacyInfos.firstIndex(where: { $0.filename == filename }) {
                    let info = legacyInfos.remove(at: i)
                    let newBounds = CGRect(x: 0, y: 0, width: info.width, height: info.height)
                    replacements.append((range: range, attachment: attachment, bounds: newBounds))
                }
            }
            // 残りは位置照合（ファイル名が取れない場合のフォールバック）
            for info in legacyInfos {
                if info.location < textStorage.length,
                   !replacements.contains(where: { $0.range.location == info.location }) {
                    let attrs = textStorage.attributes(at: UInt(info.location), effectiveRange: nil) as? [NSAttributedString.Key: Any] ?? [:]
                    if let attachment = attrs[NSAttributedString.Key.attachment] as? NSTextAttachment {
                        let newBounds = CGRect(x: 0, y: 0, width: info.width, height: info.height)
                        replacements.append((range: NSRange(location: info.location, length: 1), attachment: attachment, bounds: newBounds))
                    }
                }
            }
        }

        // 後ろから置き換えていく（位置がずれないように）
        let sortedReplacements = replacements.sorted { $0.range.location > $1.range.location }

        textStorage.beginEditing()
        for replacement in sortedReplacements {
            // 新しいattachmentを作成
            let newAttachment = NSTextAttachment()
            newAttachment.fileWrapper = replacement.attachment.fileWrapper
            newAttachment.bounds = replacement.bounds

            // 画像を取得してカスタムセルを設定（縦書き対応）。
            // 既存セル/添付が保持するデコード済み NSImage を優先的に再利用し、
            // fileWrapper からの再デコード（全画像分で重く、ロード時のビーチボール
            // 要因）を避ける。再利用できない場合のみ fileWrapper から復元する。
            let reusedImage = (replacement.attachment.attachmentCell as? NSTextAttachmentCell)?.image
                ?? replacement.attachment.image
            let image: NSImage?
            if let reusedImage {
                image = reusedImage
            } else if let fileWrapper = replacement.attachment.fileWrapper, fileWrapper.isRegularFile,
                      let data = fileWrapper.regularFileContents {
                image = NSImage(data: data)
            } else {
                image = nil
            }
            if let image {
                let cell = ResizableImageAttachmentCell(image: image, displaySize: replacement.bounds.size)
                newAttachment.attachmentCell = cell
            }

            // 元の属性（段落スタイル等）を保持してアタッチメントのみ置き換える
            let originalAttrs = textStorage.attributes(at: UInt(replacement.range.location), effectiveRange: nil) as? [NSAttributedString.Key: Any] ?? [:]
            var newAttrs = originalAttrs
            newAttrs[NSAttributedString.Key.attachment] = newAttachment
            let attachmentString = NSAttributedString(string: "\u{FFFC}", attributes: newAttrs)
            textStorage.replaceCharacters(in: replacement.range, with: attachmentString)
        }
        textStorage.endEditing()
    }

    override func data(ofType typeName: String) throws -> Data {
        // 保存時は既存の documentType を使用する
        // （autosave等で typeName が実際の書類タイプと異なる場合があるため）
        let docType = self.documentType

        // ドキュメントタイプに応じて保存
        if docType == .plain {
            // プレーンテキストの場合
            return try dataForPlainText()
        } else {
            // RTFまたはRTFDの場合はNSAttributedStringを使用
            var options: [NSAttributedString.DocumentAttributeKey: Any] = [
                .documentType: docType
            ]

            // Document properties を document attributes に設定
            if let properties = presetData?.properties {
                if !properties.author.isEmpty {
                    options[.author] = properties.author
                }
                if !properties.company.isEmpty {
                    options[.company] = properties.company
                }
                if !properties.copyright.isEmpty {
                    options[.copyright] = properties.copyright
                }
                if !properties.title.isEmpty {
                    options[.title] = properties.title
                }
                if !properties.subject.isEmpty {
                    options[.subject] = properties.subject
                }
                if !properties.keywords.isEmpty {
                    // keywords はカンマ区切りの文字列を配列に変換
                    let keywordsArray = properties.keywords.components(separatedBy: ",").map { $0.trimmingCharacters(in: .whitespaces) }
                    options[.keywords] = keywordsArray
                }
                if !properties.comment.isEmpty {
                    options[.comment] = properties.comment
                }
            }

            // ビュー・ページ設定を document attributes に設定
            setViewAndPageLayoutDocumentAttributes(&options)

            // 書き出し用の加工はすべてクローンに対して行う (makeStorageForSave 参照)
            let storageForSave = makeStorageForSave()
            let saveRange = NSRange(location: 0, length: storageForSave.length)

            do {
                let data = try storageForSave.data(from: saveRange, documentAttributes: options)
                // 割合で指定した表の幅を、読み込んだときの値に戻す (RTFPercentWidth)
                return docType == .rtf ? RTFPercentWidth.restoring(inRTF: data, originals: rtfPercentWidths) : data
            } catch {
                throw NSError(domain: NSOSStatusErrorDomain, code: unimpErr, userInfo: [
                    NSLocalizedDescriptionKey: "Could not write \(docType == .rtf ? "RTF" : "RTFD") document: \(error.localizedDescription)"
                ])
            }
        }
    }

    /// リッチテキスト → プレーンテキスト変換時に適用する既定値。
    ///
    /// 環境設定「エンコーディング」の保存時の指定は、ここでだけ使う。JeditΩ とテキストエディットが
    /// 同じ仕様で、Ω のヘルプにも「リッチテキストからプレーンテキストに変換したときに、
    /// ここでの指定が反映されます」と明記されている。既存のプレーンテキスト書類の保存では
    /// 使わない (使うと、開いた書類が上書き保存や自動保存のたびに別のエンコーディングへ
    /// 変換されてしまう)。
    static func plainTextConversionDefaults() -> (encoding: String.Encoding, lineEnding: LineEnding, hasBOM: Bool) {
        let defaults = UserDefaults.standard

        // エンコーディング (自動 = UTF-8)
        let encodingInt = defaults.integer(forKey: UserDefaults.Keys.plainTextEncodingForWrite)
        let specified = encodingInt > 0 ? String.Encoding(rawValue: UInt(encodingInt)) : nil
        let encoding = (specified.map { EncodingManager.isValidEncoding($0) } == true) ? specified! : .utf8

        // 改行コード (自動 = LF)
        let lineEndingInt = defaults.integer(forKey: UserDefaults.Keys.plainTextLineEndingForWrite)
        let lineEnding = lineEndingInt < 0 ? LineEnding.lf : (LineEnding(rawValue: lineEndingInt) ?? .lf)

        // BOM (自動 = 付けない)
        let bomInt = defaults.integer(forKey: UserDefaults.Keys.plainTextBomForWrite)
        let hasBOM = bomInt == 1

        return (encoding, lineEnding, hasBOM)
    }

    /// プレーンテキストの保存データを生成
    ///
    /// エンコーディング・改行コード・BOM は書類の値 (開いたときの判定結果、または
    /// ツールバー・書類情報パネル・保存パネルで選んだ値) で保存する。
    /// 環境設定「エンコーディング」の保存時の指定はここでは使わない。使うと、開いた書類が
    /// 縦書きの切り替えなど本文以外の変更で保存されただけで、別のエンコーディングへ
    /// 変換されてしまう。その指定はリッチテキスト → プレーンテキスト変換のときだけ使う
    /// (plainTextConversionDefaults 参照。JeditΩ・テキストエディットと同じ仕様)。
    func dataForPlainText() throws -> Data {
        // テキストを取得し、改行コードを変換
        #if JEDIT_PRO
        // ルビ・傍点属性を青空文庫記法に展開してから保存する。
        // 順序: 傍点 → ルビ (ルビの《》が対象と傍点注記の間に正しく入る)
        let storageForSave = NSMutableAttributedString(attributedString: textStorage)
        AozoraBoutenParser.embedAnnotationsAsAozora(in: storageForSave)
        AozoraRubyParser.embedAnnotationsAsAozora(in: storageForSave)
        let string = storageForSave.string
        #else
        let string = textStorage.string
        #endif
        return try encodedDataForSaving(convertLineEndings(in: string, to: lineEnding))
    }

    /// 書類のエンコーディングと BOM で、ファイルに書くデータを作る (改行コードは変えない)。
    /// 変換できない文字があれば、知らせてから UTF-8 で書く。
    func encodedDataForSaving(_ text: String) throws -> Data {
        // 1. エンコーディングと、BOM を付加するかどうかを決定
        let saveEncoding = EncodingManager.isValidEncoding(documentEncoding) ? documentEncoding : .utf8
        let shouldAddBOM = hasBOM

        // 2. 保存時のエンコーディング変換（読み込み時の逆変換）
        let string = applyEncodingSaveConversions(text, encoding: saveEncoding)

        // 3. 指定エンコーディングでエンコード
        var encodedData: Data?
        var usedEncoding = saveEncoding
        var needsFallback = false

        encodedData = string.data(using: saveEncoding)

        // エンコード成功してもラウンドトリップで確認（ロスレス変換かどうか）
        if let data = encodedData {
            // デコードして元のテキストと一致するか確認
            if let decoded = String(data: data, encoding: saveEncoding) {
                if decoded != string {
                    // 変換中に文字が失われた
                    needsFallback = true
                }
            } else {
                // デコードに失敗
                needsFallback = true
            }
        } else {
            // エンコード自体が失敗
            needsFallback = true
        }

        // エンコード失敗またはロスのある変換の場合はアラートを表示してUTF-8にフォールバック
        if needsFallback {
            showEncodingFailureAlert(encoding: saveEncoding)
            usedEncoding = .utf8
            encodedData = string.data(using: .utf8)
        }

        guard var data = encodedData else {
            throw NSError(domain: NSOSStatusErrorDomain, code: unimpErr, userInfo: [
                NSLocalizedDescriptionKey: "Could not encode text"
            ])
        }

        // 4. BOMを付加（必要な場合）
        if shouldAddBOM {
            data = addBOM(to: data, encoding: usedEncoding)
        }

        // 保存に使用したエンコーディングでDocumentのプロパティを更新
        self.documentEncoding = usedEncoding
        self.hasBOM = shouldAddBOM

        return data
    }

    /// 改行コードを変換
    func convertLineEndings(in string: String, to lineEnding: LineEnding) -> String {
        // まず全ての改行を統一（CRLF → LF, CR → LF）
        var result = string.replacingOccurrences(of: "\r\n", with: "\n")
        result = result.replacingOccurrences(of: "\r", with: "\n")

        // 目的の改行コードに変換
        switch lineEnding {
        case .lf:
            return result // すでにLF
        case .cr:
            return result.replacingOccurrences(of: "\n", with: "\r")
        case .crlf:
            return result.replacingOccurrences(of: "\n", with: "\r\n")
        }
    }

    /// 改行コードをLFに統一（読み込み時に使用、任意のスレッドから呼び出し可能）
    /// 置換は `.literal` (文字コードの単純比較) で行う。オプションなしだと Unicode の
    /// 正規化をしながら比較するため、置換が 1 つも無くても大きなファイルでは遅い
    /// (4.7MB で 2 回の走査に約 0.08 秒)。対象の文字には同一視される別表記がないので
    /// 結果は同じ。
    nonisolated func normalizeLineEndingsToLF(_ string: String) -> String {
        var result = string.replacingOccurrences(of: "\r\n", with: "\n", options: .literal)
        result = result.replacingOccurrences(of: "\r", with: "\n", options: .literal)
        return result
    }

    /// Shift_JIS読み込み時の文字変換（Preferencesの設定に基づく、任意のスレッドから呼び出し可能）
    /// - Parameters:
    ///   - string: 変換対象の文字列
    ///   - encoding: ファイルのエンコーディング
    /// - Returns: 変換後の文字列
    nonisolated func applyEncodingConversions(_ string: String, encoding: String.Encoding) -> String {
        let defaults = UserDefaults.standard
        var result = string

        // Shift_JISエンコーディンググループかどうかを判定
        let isShiftJIS = encoding == .shiftJIS ||
                         encoding.rawValue == CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.dosJapanese.rawValue)) ||
                         encoding.rawValue == CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.shiftJIS_X0213.rawValue))

        // Convert '¥' (0x5c) to Back Slash '\' (U+005C) when Shift_JIS encoding group
        // 直接キー文字列を使用（nonisolatedコンテキストでのアクセス）
        if defaults.bool(forKey: "JOConvertYenToBackSlash") && isShiftJIS {
            // Shift_JISでデコードした際に円記号(U+00A5)になっている可能性がある
            result = result.replacingOccurrences(of: "\u{00A5}", with: "\\", options: .literal)
        }

        // Convert '‾' (0x7e) to Tilde '~' (U+007E) when Shift_JIS encoding group
        if defaults.bool(forKey: "JOConvertOverlineToTilde") && isShiftJIS {
            // Shift_JISでデコードした際にオーバーライン(U+203E)になっている可能性がある
            result = result.replacingOccurrences(of: "\u{203E}", with: "~", options: .literal)
        }

        // Convert FULLWIDTH TILDE '～' (U+FF5E) to WAVE DASH '〜' (U+301C)
        // これはエンコーディングに関係なく適用
        // (置換はどれも .literal。理由は normalizeLineEndingsToLF と同じ)
        if defaults.bool(forKey: "JOConvertFullWidthTidle") {
            result = result.replacingOccurrences(of: "\u{FF5E}", with: "\u{301C}", options: .literal)
        }

        return result
    }

    /// Shift_JIS保存時の文字変換（読み込み時の逆変換、Preferencesの設定に基づく）
    /// - Parameters:
    ///   - string: 変換対象の文字列
    ///   - encoding: 保存先のエンコーディング
    /// - Returns: 変換後の文字列
    func applyEncodingSaveConversions(_ string: String, encoding: String.Encoding) -> String {
        let defaults = UserDefaults.standard
        var result = string

        // Shift_JISエンコーディンググループかどうかを判定
        let isShiftJIS = encoding == .shiftJIS ||
                         encoding.rawValue == CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.dosJapanese.rawValue)) ||
                         encoding.rawValue == CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.shiftJIS_X0213.rawValue))

        // Convert Back Slash '\' (U+005C) to '¥' (U+00A5) when Shift_JIS encoding group
        // 読み込み時に U+00A5 → U+005C に変換したものを元に戻し、
        // 確実に 0x5c として保存されるようにする
        if defaults.bool(forKey: UserDefaults.Keys.convertYenToBackSlash) && isShiftJIS {
            result = result.replacingOccurrences(of: "\\", with: "\u{00A5}")
        }

        return result
    }

    /// BOMを追加
    func addBOM(to data: Data, encoding: String.Encoding) -> Data {
        var result = Data()

        switch encoding {
        case .utf8:
            // UTF-8 BOM: EF BB BF
            result.append(contentsOf: [0xEF, 0xBB, 0xBF])
        case .utf16BigEndian:
            // UTF-16 BE BOM: FE FF
            result.append(contentsOf: [0xFE, 0xFF])
        case .utf16LittleEndian:
            // UTF-16 LE BOM: FF FE
            result.append(contentsOf: [0xFF, 0xFE])
        case .utf16, .utf32:
            // エンディアン未指定の Unicode (.utf16 / .utf32) は、String.data(using:)
            // が既に先頭へ BOM を付けて返す。ここで再付加すると BOM が二重になり、
            // 再オープン時に 2 つ目が本文先頭の ZWNBSP として混入するため、何もしない。
            return data
        case .utf32BigEndian:
            // UTF-32 BE BOM: 00 00 FE FF
            result.append(contentsOf: [0x00, 0x00, 0xFE, 0xFF])
        case .utf32LittleEndian:
            // UTF-32 LE BOM: FF FE 00 00
            result.append(contentsOf: [0xFF, 0xFE, 0x00, 0x00])
        default:
            // その他のエンコーディングはBOMなし
            return data
        }

        result.append(data)
        return result
    }

    /// エンコーディング変換失敗時のアラートを表示（同期的に表示）
    func showEncodingFailureAlert(encoding: String.Encoding) {
        let alert = NSAlert()
        alert.messageText = "Encoding Conversion Failed".localized
        alert.informativeText = String(format: "The text could not be converted to %@. The file will be saved as UTF-8 instead.".localized, String.localizedName(of: encoding))
        alert.alertStyle = .warning
        alert.addButton(withTitle: "OK".localized)

        // 常にモーダルで表示（保存処理をブロックしてユーザーの確認を待つ）
        alert.runModal()
    }

    override nonisolated func read(from data: Data, ofType typeName: String) throws {
        // Markdown タイプの場合は通常 RTF として扱う
        // （Duplicate 時に data(ofType:) が RTF を返すため、
        //  read(from data:) でも RTF として読み込む必要がある）
        // ただし「Markdown をプレーンテキストで開く」が ON の時は、
        // RTF パスで documentAttributes[.readOnly] が読み取り専用として
        // 適用されてしまうのを避けるため、プレーンテキストとして読み込む。
        let effectiveTypeName: String
        if Self.isMarkdownType(typeName) {
            if UserDefaults.standard.bool(forKey: "openMarkdownAsPlainText") || isReloadingMarkdownSource {
                effectiveTypeName = "public.plain-text"
            } else {
                effectiveTypeName = "public.rtf"
            }
        } else if typeName == "public.plain-text" && Self.dataIsRTF(data) {
            // autosave 復元時: .txt 拡張子だが実際のデータが RTF の場合は RTF として読み込む
            // （data(ofType:) は documentType に基づいて RTF データを生成するが、
            //  autosave ファイルの拡張子が .txt のため、復元時に plain text として渡される）
            effectiveTypeName = "public.rtf"
        } else {
            effectiveTypeName = typeName
        }

        // ドキュメントタイプを判定
        let docType: NSAttributedString.DocumentType
        switch effectiveTypeName {
        case "public.rtf":
            docType = .rtf
        case "com.apple.rtfd":
            docType = .rtfd
        default:
            docType = .plain
        }

        // ドキュメントタイプに応じて読み込み
        if docType == .plain {
            // プレーンテキストの場合

            // 末尾が NUL で埋まった壊れたファイル (書き込み・同期の中断跡) は、
            // NUL を取り除いて開く。残すとバイナリ判定やエンコーディング判定で弾かれる。
            let data = Self.trimmingTrailingNULPadding(data)

            // ファイルURLを取得（MainActorでfileURLにアクセス）
            let currentFileURL = MainActor.assumeIsolated {
                self.fileURL
            }

            // BOMの有無を検出
            let bomDetected = EncodingDetector.shared.hasBOM(data)

            // PDF・画像などテキストでないファイルを開こうとした場合、
            // エンコーディングをどう選んでも意味のあるテキストにはならない。
            // 無駄なエンコーディング選択ダイアログを出さず、テキストでない旨のエラーにする。
            if EncodingDetector.shared.dataLooksBinary(data) {
                #if DEBUG
                Swift.print("Result: NOT A TEXT FILE (binary data detected)")
                Swift.print("=== Encoding Detection End ===\n")
                #endif
                throw NSError(domain: NSCocoaErrorDomain, code: NSFileReadCorruptFileError, userInfo: [
                    NSLocalizedDescriptionKey: "This file is not a text file and cannot be opened.".localized
                ])
            }

            // Preferencesの Opening Encoding 設定を取得（直接キー文字列を使用）
            // 設定値が壊れている (実在しないエンコーディング) 場合は「自動」として扱う。
            // そのまま指定エンコーディングとして使うと、開くたびに選択ダイアログが出る。
            let preferredEncodingInt = UserDefaults.standard.integer(forKey: "JOPlainTextEncoding")
            var preferredEncoding: String.Encoding? = preferredEncodingInt <= 0 ? nil : String.Encoding(rawValue: UInt(preferredEncodingInt))
            if let candidate = preferredEncoding, !EncodingManager.isValidEncoding(candidate) {
                preferredEncoding = nil
            }

            #if DEBUG
            Swift.print("=== Encoding Detection Start ===")
            Swift.print("Data size: \(data.count) bytes")
            Swift.print("File URL: \(currentFileURL?.path ?? "none")")
            Swift.print("Preferred Encoding: \(preferredEncoding.map { String.localizedName(of: $0) } ?? "Automatic")")
            // 先頭バイトを表示（BOM確認用）
            let headerBytes = data.prefix(10).map { String(format: "%02X", $0) }.joined(separator: " ")
            Swift.print("Header bytes: \(headerBytes)")
            #endif

            // 指定されたエンコーディングがある場合はそれを使用
            if let specifiedEncoding = preferredEncoding {
                // 指定エンコーディングでデコードを試行
                if let string = EncodingDetector.shared.decodeData(data, with: specifiedEncoding) {
                    // 信頼度を計算（文字化けしていないかチェック）
                    let confidence = EncodingDetector.shared.calculateConfidence(string: string, data: data, encoding: specifiedEncoding)

                    #if DEBUG
                    Swift.print("Specified encoding decode attempt:")
                    Swift.print("  Encoding: \(String.localizedName(of: specifiedEncoding))")
                    Swift.print("  Decoded string length: \(string.count) characters")
                    Swift.print("  Confidence: \(confidence)%")
                    #endif

                    // 信頼度が閾値以上の場合のみ成功とみなす
                    if confidence >= EncodingDetector.confidenceThreshold {
                        #if DEBUG
                        Swift.print("Result: SUCCESS (specified encoding)")
                        Swift.print("  Has BOM: \(bomDetected)")
                        Swift.print("=== Encoding Detection End ===\n")
                        #endif

                        // 改行コードを判定してからLFに変換、エンコーディング変換を適用
                        let detectedLineEnding = LineEnding.detect(in: string)
                        var normalizedString = self.normalizeLineEndingsToLF(string)
                        normalizedString = self.applyEncodingConversions(normalizedString, encoding: specifiedEncoding)

                        MainActor.assumeIsolated {
                            self.documentType = .plain
                            self.documentEncoding = specifiedEncoding
                            self.hasBOM = bomDetected
                            self.lineEnding = detectedLineEnding
                            self.textStorage.replaceCharacters(in: NSRange(location: 0, length: self.textStorage.length), with: normalizedString)
                            NotificationCenter.default.post(name: Document.documentTypeDidChangeNotification, object: self)
                        }
                        return
                    }

                    #if DEBUG
                    Swift.print("Specified encoding has low confidence (\(confidence)%), asking user for selection")
                    #endif
                } else {
                    #if DEBUG
                    Swift.print("Specified encoding failed to decode, asking user for selection")
                    #endif
                }

                // 指定エンコーディングで開けなかった、または信頼度が低い場合、ユーザーに選択を求める
                // 自動判定で候補を取得
                let candidates = EncodingDetector.shared.detectEncodings(from: data, fileURL: currentFileURL)

                let selectedResult = MainActor.assumeIsolated {
                    self.showEncodingSelectionDialogModal(candidates: candidates, data: data)
                }

                guard let selectedEncoding = selectedResult,
                      let string = EncodingDetector.shared.decodeData(data, with: selectedEncoding) else {
                    throw NSError(domain: NSOSStatusErrorDomain, code: unimpErr, userInfo: [
                        NSLocalizedDescriptionKey: "Could not decode text file. No valid encoding found.".localized
                    ])
                }

                #if DEBUG
                Swift.print("User selected encoding: \(String.localizedName(of: selectedEncoding))")
                Swift.print("=== Encoding Detection End ===\n")
                #endif

                // 改行コードを判定してからLFに変換、エンコーディング変換を適用
                let detectedLineEnding = LineEnding.detect(in: string)
                var normalizedString = self.normalizeLineEndingsToLF(string)
                normalizedString = self.applyEncodingConversions(normalizedString, encoding: selectedEncoding)

                MainActor.assumeIsolated {
                    self.documentType = .plain
                    self.documentEncoding = selectedEncoding
                    self.hasBOM = bomDetected
                    self.lineEnding = detectedLineEnding
                    self.textStorage.replaceCharacters(in: NSRange(location: 0, length: self.textStorage.length), with: normalizedString)
                    NotificationCenter.default.post(name: Document.documentTypeDidChangeNotification, object: self)
                }
                return
            }

            // 「自動」の場合：エンコーディングを自動判定

            // 全候補を取得してデバッグ出力
            let allCandidates = EncodingDetector.shared.detectEncodings(from: data, fileURL: currentFileURL, stopAtConfidentUTF8: true)
            #if DEBUG
            Swift.print("--- All Encoding Candidates ---")
            for (index, candidate) in allCandidates.enumerated() {
                Swift.print("  [\(index + 1)] \(candidate.name)")
                Swift.print("      Encoding: \(candidate.encoding) (rawValue: \(candidate.encoding.rawValue))")
                Swift.print("      Confidence: \(candidate.confidence)%")
                Swift.print("      Lossy: \(candidate.usedLossyConversion)")
            }
            Swift.print("-------------------------------")
            #endif

            let outcome = EncodingDetector.shared.detectAndDecode(from: data, fileURL: currentFileURL, precomputedResults: allCandidates)

            switch outcome {
            case .success(let encoding, let string):
                // 自動判定成功
                #if DEBUG
                Swift.print("Result: SUCCESS (auto-detected)")
                Swift.print("  Selected encoding: \(String.localizedName(of: encoding))")
                Swift.print("  Encoding rawValue: \(encoding.rawValue)")
                Swift.print("  Decoded string length: \(string.count) characters")
                Swift.print("  Has BOM: \(bomDetected)")
                Swift.print("=== Encoding Detection End ===\n")
                #endif

                // 改行コードを判定してからLFに変換、エンコーディング変換を適用
                let detectedLineEnding = LineEnding.detect(in: string)
                var normalizedString = self.normalizeLineEndingsToLF(string)
                normalizedString = self.applyEncodingConversions(normalizedString, encoding: encoding)

                MainActor.assumeIsolated {
                    self.documentType = .plain
                    self.documentEncoding = encoding
                    self.hasBOM = bomDetected
                    self.lineEnding = detectedLineEnding
                    self.textStorage.replaceCharacters(in: NSRange(location: 0, length: self.textStorage.length), with: normalizedString)
                    NotificationCenter.default.post(name: Document.documentTypeDidChangeNotification, object: self)
                }

            case .needsUserSelection(let candidates):
                // 信頼度が低い場合、ユーザーに選択を求める
                #if DEBUG
                Swift.print("Result: NEEDS USER SELECTION (low confidence)")
                Swift.print("  Candidates count: \(candidates.count)")
                if let best = candidates.first {
                    Swift.print("  Best candidate: \(best.name) (\(best.confidence)%)")
                }
                Swift.print("=== Encoding Detection End ===\n")
                #endif

                // ドキュメントを開く前にモーダルダイアログでエンコーディングを選択させる
                let selectedResult = MainActor.assumeIsolated {
                    self.showEncodingSelectionDialogModal(candidates: candidates, data: data)
                }

                guard let selectedEncoding = selectedResult,
                      let string = EncodingDetector.shared.decodeData(data, with: selectedEncoding) else {
                    throw NSError(domain: NSOSStatusErrorDomain, code: unimpErr, userInfo: [
                        NSLocalizedDescriptionKey: "Could not decode text file. No valid encoding found.".localized
                    ])
                }

                #if DEBUG
                Swift.print("User selected encoding: \(String.localizedName(of: selectedEncoding))")
                #endif

                // 改行コードを判定してからLFに変換、エンコーディング変換を適用
                let detectedLineEnding = LineEnding.detect(in: string)
                var normalizedString = self.normalizeLineEndingsToLF(string)
                normalizedString = self.applyEncodingConversions(normalizedString, encoding: selectedEncoding)

                MainActor.assumeIsolated {
                    self.documentType = .plain
                    self.documentEncoding = selectedEncoding
                    self.hasBOM = bomDetected
                    self.lineEnding = detectedLineEnding
                    self.textStorage.replaceCharacters(in: NSRange(location: 0, length: self.textStorage.length), with: normalizedString)
                    NotificationCenter.default.post(name: Document.documentTypeDidChangeNotification, object: self)
                }

            case .failure:
                #if DEBUG
                Swift.print("Result: FAILURE")
                Swift.print("=== Encoding Detection End ===\n")
                #endif

                throw NSError(domain: NSOSStatusErrorDomain, code: unimpErr, userInfo: [
                    NSLocalizedDescriptionKey: "Could not decode text file.".localized
                ])
            }
        } else {
            // RTFまたはRTFDの場合はNSAttributedStringを使用
            let options: [NSAttributedString.DocumentReadingOptionKey: Any] = [
                .documentType: docType
            ]

            do {
                var documentAttributes: NSDictionary?
                // 割合で指定した表の幅を、読む前に直す (RTFPercentWidth)
                let (readData, percentWidths) = docType == .rtf ? RTFPercentWidth.correcting(inRTF: data) : (data, [:])
                let attributedString = try NSAttributedString(data: readData, options: options, documentAttributes: &documentAttributes)

                // メインアクターで実行
                MainActor.assumeIsolated {
                    self.documentType = docType
                    self.rtfPercentWidths = percentWidths
                    self.textStorage.setAttributedString(attributedString)

                    // すべての画像アタッチメントを ResizableImageAttachmentCell に変換
                    // （デフォルト NSTextAttachmentCell のグレー枠を防止）
                    if docType == .rtfd || docType == .rtf {
                        self.convertAllImageAttachmentsToResizableCell()
                    }

                    // Document attributes から properties を取得して反映
                    if let attrs = documentAttributes as? [NSAttributedString.DocumentAttributeKey: Any] {
                        self.applyDocumentAttributesToProperties(attrs)
                    }

                    NotificationCenter.default.post(name: Document.documentTypeDidChangeNotification, object: self)
                }
            } catch {
                // RTF/RTFDとしてパースできなかった場合、プレーンテキストとしてフォールバック
                // （拡張子が .rtf でも中身がプレーンテキストのファイルに対応）
                if docType == .rtf && !Self.dataIsRTF(data) {
                    try self.read(from: data, ofType: "public.plain-text")
                    return
                }
                throw NSError(domain: NSOSStatusErrorDomain, code: unimpErr, userInfo: [
                    NSLocalizedDescriptionKey: "Could not read \(docType == .rtf ? "RTF" : "RTFD") document: \(error.localizedDescription)"
                ])
            }
        }
    }

    /// Document attributes から properties を取得して presetData に反映
    /// ファイルにプロパティがある場合のみ上書き、ない場合はSettingsの値を維持
    func applyDocumentAttributesToProperties(_ attrs: [NSAttributedString.DocumentAttributeKey: Any]) {
        // presetData がなければ作成
        if presetData == nil {
            presetData = createDefaultPresetDataForCurrentDocumentType()
        }

        // ファイルの属性から値を設定（空でない場合のみ上書き）
        if let author = attrs[.author] as? String, !author.isEmpty {
            presetData?.properties.author = author
        }
        if let company = attrs[.company] as? String, !company.isEmpty {
            presetData?.properties.company = company
        }
        if let copyright = attrs[.copyright] as? String, !copyright.isEmpty {
            presetData?.properties.copyright = copyright
        }
        if let title = attrs[.title] as? String, !title.isEmpty {
            presetData?.properties.title = title
        }
        if let subject = attrs[.subject] as? String, !subject.isEmpty {
            presetData?.properties.subject = subject
        }
        if let keywords = attrs[.keywords] as? [String], !keywords.isEmpty {
            // 配列をカンマ区切りの文字列に変換
            presetData?.properties.keywords = keywords.joined(separator: ", ")
        }
        if let comment = attrs[.comment] as? String, !comment.isEmpty {
            presetData?.properties.comment = comment
        }

        // RTF/RTFDファイルから読み込んだ properties を一時保存
        // 拡張属性読み込み後に適用するため
        loadedDocumentAttributeProperties = presetData?.properties

        // ビュー・ページ設定を Document Attributes から一時保存
        // 拡張属性読み込み後に適用するため（Document Attributes を presetData より優先）
        loadedDocumentAttributeViewSettings = [:]
        let viewSettingKeys: [NSAttributedString.DocumentAttributeKey] = [
            .paperSize, .topMargin, .bottomMargin, .leftMargin, .rightMargin,
            .viewMode, .viewSize, .viewZoom, .backgroundColor, .defaultTabInterval,
            .textLayoutSections, .readOnly
        ]
        for key in viewSettingKeys {
            if let value = attrs[key] {
                loadedDocumentAttributeViewSettings?[key] = value
            }
        }
        // 値が一つもなければnilにする
        if loadedDocumentAttributeViewSettings?.isEmpty == true {
            loadedDocumentAttributeViewSettings = nil
        }
    }

    // MARK: - Word / OpenDocument Support

    /// XML ファイルが Word 2003 XML (WordML) 形式かどうかをファイル先頭の内容で判定
    nonisolated static func isWordMLFile(url: URL) -> Bool {
        guard let fileHandle = try? FileHandle(forReadingFrom: url) else { return false }
        defer { fileHandle.closeFile() }
        guard let headerData = try? fileHandle.read(upToCount: 1024),
              let header = String(data: headerData, encoding: .utf8) else { return false }
        // Word 2003 XML は "<?xml" で始まり、"w:wordDocument" または
        // "schemas-microsoft-com:office:word" namespace を含む
        return header.contains("w:wordDocument")
            || header.contains("schemas-microsoft-com:office:word")
            || header.contains("urn:schemas-microsoft-com:office:word")
    }

    /// Word (.doc/.docx) または OpenDocument (.odt) ファイルを読み込む
    /// 元のfileURLを維持し、readOnly（編集ロック）状態で開く
    /// - Parameters:
    ///   - url: ファイルのURL
    ///   - typeName: UTI文字列
    nonisolated func readWordOrODTDocument(from url: URL, ofType typeName: String) throws {
        let data = try Data(contentsOf: url)

        // UTI から NSAttributedString.DocumentType を判定
        let docType: NSAttributedString.DocumentType
        switch typeName {
        case "com.microsoft.word.doc":
            docType = .docFormat
        case "org.openxmlformats.wordprocessingml.document":
            docType = .officeOpenXML
        case "com.microsoft.word.wordml":
            docType = .wordML
        default:
            // .odt など：まず .officeOpenXML で試行する
            docType = .officeOpenXML
        }

        var documentAttributes: NSDictionary?
        var attributedString: NSAttributedString?

        // 指定された DocumentType で読み込みを試行
        let options: [NSAttributedString.DocumentReadingOptionKey: Any] = [
            .documentType: docType
        ]
        attributedString = try? NSAttributedString(data: data, options: options, documentAttributes: &documentAttributes)

        // 失敗した場合、DocumentType を指定せずに自動判定で再試行
        if attributedString == nil {
            documentAttributes = nil
            attributedString = try? NSAttributedString(data: data, options: [:], documentAttributes: &documentAttributes)
        }

        guard let result = attributedString else {
            let formatName: String
            switch typeName {
            case "com.microsoft.word.doc":
                formatName = "Word (.doc)"
            case "org.openxmlformats.wordprocessingml.document":
                formatName = "Word (.docx)"
            case "com.microsoft.word.wordml":
                formatName = "Word 2003 XML (.xml)"
            case "org.oasis-open.opendocument.text":
                formatName = "OpenDocument (.odt)"
            default:
                formatName = typeName
            }
            throw NSError(domain: NSCocoaErrorDomain, code: NSFileReadCorruptFileError, userInfo: [
                NSLocalizedDescriptionKey: String(format: "Could not read %@ document.".localized, formatName)
            ])
        }

        // リッチテキストとして読み込み、readOnly（編集ロック）で開く
        MainActor.assumeIsolated {
            self.documentType = .rtf
            self.textStorage.setAttributedString(result)
            self.convertAllImageAttachmentsToResizableCell()
            self.presetData = NewDocData.richText
            self.isImportedDocument = true

            // 編集ロック状態にする
            self.presetData?.view.preventEditing = true

            // Document attributes から properties を適用
            if let attrs = documentAttributes as? [NSAttributedString.DocumentAttributeKey: Any] {
                self.applyDocumentAttributesToProperties(attrs)
            }

            NotificationCenter.default.post(name: Document.documentTypeDidChangeNotification, object: self)
        }
    }

    // MARK: - Markdown Support

    /// UTI が Markdown タイプかどうかを判定
    nonisolated static func isMarkdownType(_ typeName: String) -> Bool {
        return typeName == "net.daringfireball.markdown"
    }

    // MARK: - 書類の種類 (拡張子・UTI)

    /// 書類の種類の判定に使う拡張子 (小文字、ドット無し)。
    /// - 保存済み: ファイルの拡張子
    /// - 未保存の新規書類: 設定 > 新規書類 で指定した拡張子と UTI から決める。
    ///   UTI が指定されていて拡張子がそれに合わない (初期値の txt のまま等) ときは、
    ///   UTI の代表的な拡張子を使う (例: public.html → html)
    var effectivePathExtension: String? {
        if let url = fileURL {
            let ext = url.pathExtension.lowercased()
            return ext.isEmpty ? nil : ext
        }
        return newDocumentPathExtension
    }

    /// 書類の種類の判定に使うファイル名 (ファイル名のパターン照合用)。
    /// 未保存の新規書類では、表示名に effectivePathExtension を付けたもの
    var effectiveFileName: String? {
        if let url = fileURL { return url.lastPathComponent }
        guard let ext = newDocumentPathExtension else { return nil }
        let base = (displayName as NSString? ?? "Untitled").deletingPathExtension
        return (base.isEmpty ? "Untitled" : base) + "." + ext
    }

    /// 未保存の新規書類の拡張子 (設定 > 新規書類 の拡張子と UTI から)
    private var newDocumentPathExtension: String? {
        let ext = (presetData?.format.fileExtension ?? "")
            .trimmingCharacters(in: CharacterSet(charactersIn: ". "))
            .lowercased()
        if let typeName = newDocumentPresetUTI, !typeName.isEmpty,
           let type = UTType(typeName),
           type != .text, type != .plainText, type != .utf8PlainText {
            // 拡張子が UTI に合っていればその拡張子、合わなければ UTI の代表的な拡張子
            if !ext.isEmpty, let extType = UTType(filenameExtension: ext), extType.conforms(to: type) {
                return ext
            }
            if let preferred = type.preferredFilenameExtension?.lowercased() {
                return preferred
            }
            if Self.isMarkdownUTI(typeName) { return "md" }
        }
        return ext.isEmpty ? nil : ext
    }

    /// Markdown の書類か (拡張子が Markdown のもの、または UTI が Markdown のもの)
    /// 表示がプレーン・リッチのどちらかは問わない。
    /// 未保存の新規書類は、設定 > 新規書類 で指定した拡張子・UTI で判定する
    var isMarkdownFileOrType: Bool {
        if let ext = effectivePathExtension, Self.markdownExtensions.contains(ext) { return true }
        if fileURL == nil, let presetUTI = newDocumentPresetUTI, !presetUTI.isEmpty,
           Self.isMarkdownUTI(presetUTI) {
            return true
        }
        if let typeName = fileType, Self.isMarkdownUTI(typeName) { return true }
        if let url = fileURL,
           let type = (try? url.resourceValues(forKeys: [.contentTypeKey]))?.contentType,
           Self.isMarkdownUTI(type.identifier) {
            return true
        }
        return false
    }

    /// Markdown のソースをプレーンテキストで編集中か
    /// (Markdown の書類で、プレーンテキスト表示のとき)
    var isMarkdownSource: Bool {
        return documentType == .plain && isMarkdownFileOrType
    }

    /// エンコーディング・改行コード・BOM の値を表示する書類か
    /// (プレーンテキストと、開いたときの値のまま保存する整形表示の Markdown)
    var showsTextFormat: Bool {
        return documentType == .plain || isMarkdownDocument
    }

    /// エンコーディング・改行コード・BOM を変更できるか。ツールバーと書類情報パネルで共通。
    /// Markdown は開いたときの値のまま保存するので、書き込み禁止を解除したソース表示でも
    /// 変更できない (「プレーンテキストとして開く」で開いたものは変更できる)。
    var canChangeTextFormat: Bool {
        return documentType == .plain && !(isUnlockedMarkdownSource && isMarkdownSource)
    }

    /// UTI が Markdown か (net.daringfireball.markdown と、それに準拠する型)
    nonisolated static func isMarkdownUTI(_ typeName: String) -> Bool {
        if isMarkdownType(typeName) { return true }
        guard let type = UTType(typeName),
              let markdown = UTType("net.daringfireball.markdown") else { return false }
        return type.conforms(to: markdown)
    }

    /// ファイル拡張子が Markdown かどうかを判定
    nonisolated static let markdownExtensions: Set<String> = ["md", "markdown", "mdown", "mkd", "mkdn", "mdwn"]

    nonisolated static func isMarkdownFile(url: URL) -> Bool {
        return markdownExtensions.contains(url.pathExtension.lowercased())
    }

    /// ファイルの内容が実際には RTF かどうかを先頭バイトで判定
    /// 拡張子が .md でも中身が RTF の場合にMarkdownパーサーのフリーズを防ぐ
    nonisolated static func isActuallyRTF(url: URL) -> Bool {
        guard let fh = try? FileHandle(forReadingFrom: url) else { return false }
        defer { fh.closeFile() }
        guard let header = try? fh.read(upToCount: 6) else { return false }
        // RTF ファイルは "{\\rtf1" で始まる
        return header.starts(with: [0x7B, 0x5C, 0x72, 0x74, 0x66, 0x31])  // {\rtf1
    }

    /// Markdown (.md) ファイルを読み込む
    /// リッチテキストに変換し、readOnly（編集ロック）で開く
    nonisolated func readMarkdownDocument(from url: URL) throws {
        let data = try Data(contentsOf: url)

        // デコードする。Markdown ファイルは通常 UTF-8 なのでまず UTF-8 で読み、
        // 読めなければ (UTF-16 等) エンコーディングを判定して読む
        let markdownText: String
        let fileEncoding: String.Encoding
        if let string = EncodingDetector.shared.decodeData(data, with: .utf8) {
            markdownText = string
            fileEncoding = .utf8
        } else if case .success(let encoding, let string) = EncodingDetector.shared.detectAndDecode(
                    from: data, fileURL: url, allowUserSelection: false) {
            markdownText = string
            fileEncoding = encoding
        } else {
            throw NSError(domain: NSCocoaErrorDomain, code: NSFileReadCorruptFileError, userInfo: [
                NSLocalizedDescriptionKey: "Could not read Markdown document.".localized
            ])
        }
        let bomDetected = EncodingDetector.shared.hasBOM(data)
        let detectedLineEnding = LineEnding.detect(in: markdownText)

        let baseURL = url.deletingLastPathComponent()

        // Markdownの実際のパースはshowWindows()で行う（テキストコンテナサイズ確定後）
        // ここではメタデータとプリセットのみ設定
        MainActor.assumeIsolated {
            self.documentType = .rtf
            // ファイルの実際のエンコーディング・BOM・改行コードを書類に設定する。
            // 設定しないと init() で入る新規書類の設定の値が残り、ソース表示 (プレーン) で
            // 保存したときにその値 (例: UTF-16) で書き出されて、元と違う形式になる
            self.documentEncoding = fileEncoding
            self.hasBOM = bomDetected
            self.lineEnding = detectedLineEnding
            // 仮の空コンテンツを設定（ウインドウ表示後に実際のMarkdownをパースする）
            self.textStorage.setAttributedString(NSAttributedString(string: Self.markdownPlaceholder))
            self.presetData = NewDocData.richText
            self.isImportedDocument = true
            self.isMarkdownDocument = true
            self.originalMarkdownText = markdownText
            self.markdownSourceAwaitingRender = markdownText

            // Markdown 用の行間設定（lineHeightMultiple = 1.8）
            self.presetData?.format.lineHeightMultiple = 1.8

            // 編集ロック状態にする
            self.presetData?.view.preventEditing = true

            NotificationCenter.default.post(name: Document.documentTypeDidChangeNotification, object: self)
        }
    }

    /// Markdown の書類としてファイルに書く内容。
    /// 本文がまだ仮の空白なら、読み込んだソースを書く。仮の空白に何かが入力されていれば、
    /// 入力した分だけで上書きすることも、入力を黙って捨てることもないよう、保存を断る。
    func markdownTextToSave(to url: URL) throws -> String {
        if let source = markdownSourceAwaitingRender {
            guard textStorage.string == Self.markdownPlaceholder else {
                throw NSError(domain: NSCocoaErrorDomain, code: NSFileWriteUnknownError, userInfo: [
                    NSLocalizedDescriptionKey: String(format: "The document “%@” was not saved.".localized, url.lastPathComponent),
                    NSLocalizedRecoverySuggestionErrorKey: "The document’s text couldn’t be displayed, so it wasn’t saved, to protect the file. Copy what you typed, then close the document and open it again.".localized,
                ])
            }
            return source
        }
        // 元の Markdown テキストがあればそのまま使う（編集許可時にクリアされる）
        // なければ NSAttributedString → Markdown 逆変換 (改行は LF なので、書類の改行コードにする)
        return originalMarkdownText
            ?? convertLineEndings(in: MarkdownParser.markdownString(from: textStorage), to: lineEnding)
    }

    /// 整形するまでの間、本文に入れておく仮の内容
    static let markdownPlaceholder = " "

    // MARK: - Text Clipping Support

    /// テキストクリッピングファイルを読み込む
    /// - Parameter url: テキストクリッピングファイルのURL
    nonisolated func readTextClipping(from url: URL) throws {
        // テキストクリッピングファイル（単一ファイルまたはパッケージ）を読み込む
        let fileManager = FileManager.default

        var isDirectory: ObjCBool = false
        guard fileManager.fileExists(atPath: url.path, isDirectory: &isDirectory) else {
            throw NSError(domain: NSCocoaErrorDomain, code: NSFileReadNoSuchFileError, userInfo: [
                NSLocalizedDescriptionKey: "Text clipping file not found"
            ])
        }

        // パッケージ（ディレクトリ）の場合
        if isDirectory.boolValue {
            try readTextClippingPackage(from: url)
            return
        }

        // 単一ファイルの場合 - バイナリplistを読み込む
        let data = try Data(contentsOf: url)
        try parseTextClippingData(data)
    }

    /// テキストクリッピングパッケージを読み込む
    nonisolated func readTextClippingPackage(from url: URL) throws {
        // パッケージ内のファイルを探索
        // 通常は拡張属性にデータが格納されているか、内部にplistがある

        // まず拡張属性 com.apple.ResourceFork を試す
        if let resourceForkData = try? getExtendedAttribute(named: "com.apple.ResourceFork", at: url) {
            // ResourceForkからデータを読み込む（旧形式）
            // ここでは単純にバイナリplistとして試す
            do {
                try parseTextClippingData(resourceForkData)
                return
            } catch {
                // 続行
            }
        }

        // パッケージ内のplistファイルを探す
        let fileManager = FileManager.default
        if let contents = try? fileManager.contentsOfDirectory(at: url, includingPropertiesForKeys: nil) {
            for fileURL in contents {
                if fileURL.pathExtension == "plist" {
                    let plistData = try Data(contentsOf: fileURL)
                    try parseTextClippingData(plistData)
                    return
                }
            }
        }

        throw NSError(domain: NSCocoaErrorDomain, code: NSFileReadCorruptFileError, userInfo: [
            NSLocalizedDescriptionKey: "Could not read text clipping package"
        ])
    }

    /// 拡張属性を取得
    nonisolated func getExtendedAttribute(named name: String, at url: URL) throws -> Data? {
        let path = url.path
        let length = getxattr(path, name, nil, 0, 0, XATTR_NOFOLLOW)
        guard length > 0 else { return nil }

        var data = Data(count: length)
        let result = data.withUnsafeMutableBytes { buffer in
            getxattr(path, name, buffer.baseAddress, length, 0, XATTR_NOFOLLOW)
        }
        guard result == length else { return nil }
        return data
    }

    /// テキストクリッピングのデータをパースしてテキストを抽出
    nonisolated func parseTextClippingData(_ data: Data) throws {
        // バイナリplistとしてデコード
        guard let plist = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any] else {
            throw NSError(domain: NSCocoaErrorDomain, code: NSFileReadCorruptFileError, userInfo: [
                NSLocalizedDescriptionKey: "Could not parse text clipping data as property list"
            ])
        }

        // UTI-Dataディクショナリを取得
        guard let utiData = plist["UTI-Data"] as? [String: Any] else {
            throw NSError(domain: NSCocoaErrorDomain, code: NSFileReadCorruptFileError, userInfo: [
                NSLocalizedDescriptionKey: "Text clipping does not contain UTI-Data"
            ])
        }

        // ヘルパー関数: 様々な型からDataを取得
        func extractData(from value: Any?) -> Data? {
            if let data = value as? Data {
                return data
            }
            if let nsData = value as? NSData {
                return nsData as Data
            }
            // 文字列の場合はUTF-8でエンコード
            if let string = value as? String {
                return string.data(using: .utf8)
            }
            return nil
        }

        // リッチテキスト（RTF/RTFD）を優先的に試す
        // 1. com.apple.flat-rtfd (RTFD flattened)
        if let rtfdData = extractData(from: utiData["com.apple.flat-rtfd"]) {
            if let attributedString = NSAttributedString(rtfd: RTFPercentWidth.corrected(flatRTFD: rtfdData), documentAttributes: nil) {
                MainActor.assumeIsolated {
                    self.documentType = .rtfd
                    self.textStorage.setAttributedString(attributedString)
                    self.convertAllImageAttachmentsToResizableCell()
                    self.presetData = NewDocData.richText
                    // 新規ファイルとして扱う（fileURLをnilに）
                    self.fileURL = nil
                    NotificationCenter.default.post(name: Document.documentTypeDidChangeNotification, object: self)
                }
                return
            }
        }

        // 2. public.rtf
        if let rtfData = extractData(from: utiData["public.rtf"]),
           let attributedString = try? NSAttributedString(data: RTFPercentWidth.corrected(rtf: rtfData), options: [.documentType: NSAttributedString.DocumentType.rtf], documentAttributes: nil) {
            MainActor.assumeIsolated {
                self.documentType = .rtf
                self.textStorage.setAttributedString(attributedString)
                self.convertAllImageAttachmentsToResizableCell()
                self.presetData = NewDocData.richText
                // 新規ファイルとして扱う（fileURLをnilに）
                self.fileURL = nil
                NotificationCenter.default.post(name: Document.documentTypeDidChangeNotification, object: self)
            }
            return
        }

        // 3. プレーンテキスト（UTF-8）
        if let utf8Data = extractData(from: utiData["public.utf8-plain-text"]),
           let text = String(data: utf8Data, encoding: .utf8) {
            MainActor.assumeIsolated {
                self.documentType = .plain
                self.textStorage.setAttributedString(NSAttributedString(string: text))
                self.presetData = NewDocData.plainText
                // 新規ファイルとして扱う（fileURLをnilに）
                self.fileURL = nil
                NotificationCenter.default.post(name: Document.documentTypeDidChangeNotification, object: self)
            }
            return
        }

        // 4. UTF-16プレーンテキスト
        if let utf16Data = extractData(from: utiData["public.utf16-plain-text"]),
           let text = String(data: utf16Data, encoding: .utf16) {
            MainActor.assumeIsolated {
                self.documentType = .plain
                self.textStorage.setAttributedString(NSAttributedString(string: text))
                self.presetData = NewDocData.plainText
                // 新規ファイルとして扱う（fileURLをnilに）
                self.fileURL = nil
                NotificationCenter.default.post(name: Document.documentTypeDidChangeNotification, object: self)
            }
            return
        }

        // 5. public.utf16-external-plain-text
        if let utf16ExtData = extractData(from: utiData["public.utf16-external-plain-text"]),
           let text = String(data: utf16ExtData, encoding: .utf16) {
            MainActor.assumeIsolated {
                self.documentType = .plain
                self.textStorage.setAttributedString(NSAttributedString(string: text))
                self.presetData = NewDocData.plainText
                // 新規ファイルとして扱う（fileURLをnilに）
                self.fileURL = nil
                NotificationCenter.default.post(name: Document.documentTypeDidChangeNotification, object: self)
            }
            return
        }

        // データが見つからない場合
        throw NSError(domain: NSCocoaErrorDomain, code: NSFileReadCorruptFileError, userInfo: [
            NSLocalizedDescriptionKey: "Text clipping does not contain readable text data"
        ])
    }

    /// 一時保存した document attributes の properties を presetData に適用
    func applyLoadedDocumentAttributeProperties() {
        guard let loadedProperties = loadedDocumentAttributeProperties else { return }

        // RTF/RTFDファイルの document attributes から読み込んだ properties を適用
        // 空でない場合のみ上書き（Settingsの値を維持）
        if !loadedProperties.author.isEmpty {
            presetData?.properties.author = loadedProperties.author
        }
        if !loadedProperties.company.isEmpty {
            presetData?.properties.company = loadedProperties.company
        }
        if !loadedProperties.copyright.isEmpty {
            presetData?.properties.copyright = loadedProperties.copyright
        }
        if !loadedProperties.title.isEmpty {
            presetData?.properties.title = loadedProperties.title
        }
        if !loadedProperties.subject.isEmpty {
            presetData?.properties.subject = loadedProperties.subject
        }
        if !loadedProperties.keywords.isEmpty {
            presetData?.properties.keywords = loadedProperties.keywords
        }
        if !loadedProperties.comment.isEmpty {
            presetData?.properties.comment = loadedProperties.comment
        }

        // 一時保存をクリア
        loadedDocumentAttributeProperties = nil
    }

    /// 一時保存した document attributes のビュー・ページ設定を presetData に適用
    /// Document Attributes の値で presetData を上書きすることで、presetData よりも優先する
    /// - Parameter presetDataFromXattr: presetData が拡張属性から復元されている場合 true。
    ///   この場合、ウィンドウサイズ (.viewSize) とズーム (.viewZoom) は RTF 文書属性で
    ///   上書きしない。xattr の値はウィンドウを閉じるたびに更新される最新値だが、
    ///   RTF 文書属性は本文を保存した時にしか更新されないため、読み取り専用書類
    ///   (ヘルプ等、本文を保存しない) では RTF 内の古い値が毎回勝ってしまい、
    ///   「ウィンドウ位置は復元されるのにサイズだけ執筆時の値へリセットされる」
    ///   症状になる (位置 windowX/Y は RTF 文書属性に存在しないため生き残る)。
    func applyLoadedDocumentAttributeViewSettings(presetDataFromXattr: Bool = false) {
        guard let settings = loadedDocumentAttributeViewSettings else { return }

        // 用紙サイズ
        if let paperSize = settings[.paperSize] as? NSSize {
            if presetData?.printInfo == nil {
                presetData?.printInfo = .default
            }
            presetData?.printInfo?.paperWidth = paperSize.width
            presetData?.printInfo?.paperHeight = paperSize.height
        }

        // マージン
        if let top = settings[.topMargin] as? CGFloat {
            presetData?.pageLayout.topMarginPoints = top
        }
        if let bottom = settings[.bottomMargin] as? CGFloat {
            presetData?.pageLayout.bottomMarginPoints = bottom
        }
        if let left = settings[.leftMargin] as? CGFloat {
            presetData?.pageLayout.leftMarginPoints = left
        }
        if let right = settings[.rightMargin] as? CGFloat {
            presetData?.pageLayout.rightMarginPoints = right
        }

        // 表示モード（0=continuous, 1=page）
        if let viewMode = settings[.viewMode] as? Int {
            presetData?.view.pageMode = (viewMode == 1)
        }

        // ウィンドウサイズ（xattr 復元時はスキップ: xattr の方が新しい）
        if !presetDataFromXattr, let viewSize = settings[.viewSize] as? NSSize {
            presetData?.view.windowWidth = viewSize.width
            presetData?.view.windowHeight = viewSize.height
        }

        // ズーム（100 = 100%。xattr 復元時はスキップ: xattr の方が新しい）
        if !presetDataFromXattr, let viewZoom = settings[.viewZoom] as? CGFloat, viewZoom > 0 {
            presetData?.view.scale = viewZoom / 100.0
        }

        // 背景色
        if let bgColor = settings[.backgroundColor] as? NSColor {
            presetData?.fontAndColors.colors.background = CodableColor(bgColor)
        }

        // タブ幅
        if let tabInterval = settings[.defaultTabInterval] as? CGFloat, tabInterval > 0 {
            presetData?.format.tabWidthPoints = tabInterval
        }

        // 縦書き/横書き（.textLayoutSections）
        if let sections = settings[.textLayoutSections] as? [[String: Any]],
           let first = sections.first,
           let orientation = first["NSTextLayoutSectionOrientation"] as? Int {
            presetData?.format.editingDirection = (orientation == 1) ? .rightToLeft : .leftToRight
        }

        // 編集ロック状態（.readOnly）
        if let readOnly = settings[.readOnly] as? Int {
            presetData?.view.preventEditing = (readOnly > 0)
        }

        // 一時保存をクリア
        loadedDocumentAttributeViewSettings = nil
    }

    /// presetData のビュー・ページ設定を document attributes に設定する（保存時に使用）
    func setViewAndPageLayoutDocumentAttributes(_ documentAttributes: inout [NSAttributedString.DocumentAttributeKey: Any]) {
        // ページレイアウト設定（マージン）
        if let pageLayout = presetData?.pageLayout {
            documentAttributes[.topMargin] = pageLayout.topMarginPoints
            documentAttributes[.bottomMargin] = pageLayout.bottomMarginPoints
            documentAttributes[.leftMargin] = pageLayout.leftMarginPoints
            documentAttributes[.rightMargin] = pageLayout.rightMarginPoints
        }

        // 用紙サイズ
        if let printInfoData = presetData?.printInfo {
            documentAttributes[.paperSize] = NSSize(width: printInfoData.paperWidth, height: printInfoData.paperHeight)
        }

        // 表示モード（0=continuous, 1=page）
        if let viewData = presetData?.view {
            documentAttributes[.viewMode] = viewData.pageMode ? 1 : 0
            documentAttributes[.viewSize] = NSSize(width: viewData.windowWidth, height: viewData.windowHeight)
            documentAttributes[.viewZoom] = viewData.scale * 100  // 1.0 → 100
        }

        // 背景色（システムデフォルト以外の場合のみ）
        if let bgColor = presetData?.fontAndColors.colors.background {
            if !bgColor.isDynamic || bgColor.systemColorName != "textBackgroundColor" {
                documentAttributes[.backgroundColor] = bgColor.nsColor
            }
        }

        // タブ幅
        if let tabWidth = presetData?.format.tabWidthPoints, tabWidth > 0 {
            documentAttributes[.defaultTabInterval] = tabWidth
        }

        // 縦書き/横書き（.textLayoutSections）
        if let editingDirection = presetData?.format.editingDirection {
            let orientation = (editingDirection == .rightToLeft) ? 1 : 0
            let section: [String: Any] = [
                "NSTextLayoutSectionOrientation": orientation,
                "NSTextLayoutSectionRange": NSValue(range: NSRange(location: 0, length: textStorage.length))
            ]
            documentAttributes[.textLayoutSections] = [section]
        }

        // 編集ロック状態（.readOnly）
        if let preventEditing = presetData?.view.preventEditing, preventEditing {
            documentAttributes[.readOnly] = 1
        }
    }

    /// presetData から printInfo を復元
    func applyPrintInfoFromPresetData() {
        guard let printInfoData = presetData?.printInfo else { return }
        printInfoData.apply(to: self.printInfo)
    }

    /// プレーンテキストの場合、全文にBasic Font・文字色・基本の段落スタイルを適用
    ///
    /// 文字色と段落スタイルはウィンドウ側 (setupTextViews / applyPresetData) でも
    /// 同じ値を当てる。ここで読み込みの編集に含めておけば、フォント代替は
    /// 読み込みの endEditing で 1 回だけ走り、ウィンドウ側は本文に触らずに済む。
    func applyBasicFontIfPlainText() {
        loadedBasicFont = nil
        guard documentType == .plain else { return }
        guard let presetData = self.presetData else { return }

        let fontData = presetData.fontAndColors
        var attributes: [NSAttributedString.Key: Any] = [
            .foregroundColor: fontData.colors.character.nsColor,
            .paragraphStyle: presetData.format.defaultParagraphStyle,
        ]
        let basicFont = NSFont(name: fontData.baseFontName, size: fontData.baseFontSize)
        if let basicFont {
            attributes[.font] = basicFont
        }
        let range = NSRange(location: 0, length: textStorage.length)
        // 読み込み直後のプレーンテキストはフォント代替でフォントだけが異なるランに
        // 細かく分かれていることがある (5MB の TSV で 84 万ラン)。
        // 素の addAttribute だと O(ラン数²) で書類が開かなくなるので一括版を使う。
        textStorage.jeditAddAttributes(attributes, range: range)
        loadedBasicFont = basicFont
    }

    /// 現在のドキュメントタイプに応じたデフォルトのNewDocDataを作成
    /// まず書類タイプテーブルからUTI/正規表現でマッチングを試み、
    /// マッチしなければドキュメントタイプに応じたデフォルト値を使用
    func createDefaultPresetDataForCurrentDocumentType(url: URL? = nil, typeName: String? = nil) -> NewDocData {
        // 書類タイプテーブルからマッチするプリセットを検索（最後から順にテスト）
        if let url = url, let typeName = typeName,
           let matchedPreset = DocumentPresetManager.shared.findMatchingPreset(url: url, typeName: typeName) {
            return matchedPreset.data
        }

        // マッチしなかった場合: ドキュメントタイプに応じたデフォルト値
        switch documentType {
        case .plain:
            return NewDocData.plainText
        case .rtf, .rtfd:
            return NewDocData.richText
        default:
            return NewDocData.richText
        }
    }

    // MARK: - RTF Data Detection

    /// テキストの末尾に付いた NUL (0x00) の詰め物を取り除く。
    /// 書き込みや同期が中断されたファイルは、確保済みの領域が 0 のまま残ることがある。
    /// UTF-16/32 は正当な内容にも NUL を含み末尾が 0x00 で終わりうるため、
    /// BOM がある・本文側にも NUL がある・NUL が 1 バイトだけ のときは触らない。
    nonisolated static func trimmingTrailingNULPadding(_ data: Data) -> Data {
        guard let last = data.last, last == 0 else { return data }
        guard !EncodingDetector.shared.hasBOM(data) else { return data }
        guard let lastNonNUL = data.lastIndex(where: { $0 != 0 }) else { return data }
        let content = data[data.startIndex...lastNonNUL]
        guard data.endIndex - content.endIndex >= 2, !content.contains(0) else { return data }
        return Data(content)
    }

    /// データの先頭が RTF シグネチャ "{\rtf" で始まるかチェックする
    /// autosave 復元時に .txt 拡張子のファイルが実際には RTF データかどうかを判定するために使用
    nonisolated static func dataIsRTF(_ data: Data) -> Bool {
        let rtfSignature: [UInt8] = [0x7B, 0x5C, 0x72, 0x74, 0x66]  // "{\rtf"
        guard data.count >= rtfSignature.count else { return false }
        return data.prefix(rtfSignature.count).elementsEqual(rtfSignature)
    }

    // MARK: - RTF → RTFD Conversion

    /// RTF 書類を RTFD 書類へ変換する。
    ///
    /// 画像・添付を挿入した書類は RTFD で保存する必要があるが、このとき新しい書類を
    /// 作るのではなく「いま開いている書類のファイルそのもの」を `.rtf` → `.rtfd` へ
    /// 置き換える (Jedit Ω と同じ挙動)。ウィンドウ・Undo 履歴・ブックマークなどは
    /// すべてそのまま引き継がれる。
    ///
    /// sandbox ではユーザが開いたファイルと同じフォルダに新規ファイルを作る権限が
    /// ないため、`NSDocument.move(to:)` でまずファイルを改名する。改名はファイル
    /// 調整 (NSFileCoordinator) を経由し、移動先 URL へのアクセス権も引き継がれる
    /// ため、その後 RTFD パッケージとして上書き保存できる。改名直後のファイルは
    /// 中身が RTF のままなので、続けて保存し直してディスク上の状態を整合させる。
    ///
    /// - Parameter completion: 変換が完了 (または不要) した場合に true。失敗時は false。
    func convertToRTFD(completion: ((Bool) -> Void)? = nil) {
        // すでに RTFD なら何もしない
        if documentType == .rtfd {
            completion?(true)
            return
        }
        guard documentType == .rtf else {
            completion?(false)
            return
        }

        documentType = .rtfd
        updateFileTypeFromDocumentType()

        defer {
            NotificationCenter.default.post(name: Document.documentTypeDidChangeNotification, object: self)
            completion?(true)
        }

        // 未保存書類・すでに .rtfd 拡張子の書類はファイルの置き換えが不要。
        // (未保存書類は次回の保存で保存パネルが .rtfd 拡張子を提案する)
        guard let currentURL = fileURL,
              currentURL.pathExtension.lowercased() != "rtfd" else {
            return
        }

        if !replaceFileWithRTFD(at: currentURL) {
            // 置き換えできなかった場合は、元の RTF ファイルを RTFD パッケージで
            // 壊してしまわないよう fileURL を切り離し、次回保存時に保存パネルを
            // 出す従来動作に退避する。
            fileURL = nil
            autosavedContentsFileURL = nil
        }
    }

    /// ディスク上の `.rtf` ファイルを `.rtfd` パッケージへ置き換える。
    ///
    /// sandbox ではユーザが開いたファイルと同じフォルダに新しいファイルを作ることも、
    /// ファイルを改名することもできない (どちらも 513 で拒否される)。唯一許可されるのが
    /// 「関連ファイル (related items)」経由のアクセスで、
    ///
    ///   1. Info.plist の RTFD 書類タイプに `NSIsRelatedItemType` を宣言する
    ///   2. 元ファイルを `primaryPresentedItemURL`、新ファイルを `presentedItemURL` とする
    ///      NSFilePresenter を `addFilePresenter` で登録する
    ///   3. その presenter を使った NSFileCoordinator の調整下で書き込む
    ///
    /// を満たすと「同じ名前で拡張子だけ違うファイル」を作成できる。付与されたアクセス権は
    /// presenter を登録している間だけ有効なので、書類を閉じるまで保持する (close() で解除)。
    /// - Returns: 置き換えに成功した場合 true
    private func replaceFileWithRTFD(at currentURL: URL) -> Bool {
        let newURL = Document.availableRTFDURL(basedOn: currentURL)
        let presenter = RelatedItemFilePresenter(primaryItemURL: currentURL, relatedItemURL: newURL)
        NSFileCoordinator.addFilePresenter(presenter)

        var coordinatorError: NSError?
        var writeError: Error?
        NSFileCoordinator(filePresenter: presenter)
            .coordinate(writingItemAt: newURL, options: [], error: &coordinatorError) { url in
                do {
                    let wrapper = try self.fileWrapper(ofType: "com.apple.rtfd")
                    try wrapper.write(to: url, options: .atomic, originalContentsURL: nil)
                } catch {
                    writeError = error
                }
            }

        guard coordinatorError == nil, writeError == nil,
              FileManager.default.fileExists(atPath: newURL.path) else {
            Logger(subsystem: "jp.co.artman21.Jedit", category: "save")
                .error("RTFD conversion write failed: \(String(describing: coordinatorError ?? writeError as NSError?), privacy: .public)")
            // 書きかけのパッケージを残さない
            try? FileManager.default.removeItem(at: newURL)
            NSFileCoordinator.removeFilePresenter(presenter)
            return false
        }

        // 以降の保存 (Cmd+S・自動保存) でもこの presenter のアクセス権が必要になるため、
        // 書類が閉じられるまで登録したまま保持する
        relatedItemPresenter = presenter

        // 中身は新しい .rtfd に引き継がれているので元の .rtf は削除する。
        // 削除できなくても変換自体は成立しているため続行する (両方残るだけ)。
        do {
            try FileManager.default.removeItem(at: currentURL)
        } catch {
            Logger(subsystem: "jp.co.artman21.Jedit", category: "save")
                .error("RTFD conversion could not remove original: \(String(describing: error), privacy: .public)")
        }

        fileURL = newURL
        savePresetDataToExtendedAttribute(at: newURL)
        if let attrs = try? FileManager.default.attributesOfItem(atPath: newURL.path),
           let modificationDate = attrs[.modificationDate] as? Date {
            fileModificationDate = modificationDate
        }
        // ディスク上の内容と一致した状態になったので編集済みマークを落とす
        updateChangeCount(.changeCleared)
        NSDocumentController.shared.noteNewRecentDocumentURL(newURL)
        return true
    }

    /// `foo.rtf` に対する `foo.rtfd` を返す。同名のファイルがすでにある場合は
    /// `foo 2.rtfd`, `foo 3.rtfd` … と衝突しない名前にする (既存ファイルを壊さないため)。
    private static func availableRTFDURL(basedOn url: URL) -> URL {
        let directory = url.deletingLastPathComponent()
        let baseName = url.deletingPathExtension().lastPathComponent
        var candidate = directory.appendingPathComponent(baseName).appendingPathExtension("rtfd")
        var index = 2
        while FileManager.default.fileExists(atPath: candidate.path) {
            candidate = directory.appendingPathComponent("\(baseName) \(index)").appendingPathExtension("rtfd")
            index += 1
        }
        return candidate
    }
}
