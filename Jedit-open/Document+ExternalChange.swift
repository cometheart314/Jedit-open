//
//  Document+ExternalChange.swift
//  Jedit-open
//
//  外部でファイルが変更されたときの読み直し (NSDocument の自動 revert) の制御。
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
//  MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
//  GNU General Public License for more details.
//
//  You should have received a copy of the GNU General Public License
//  along with this program.  If not, see <https://www.gnu.org/licenses/>.
//

import Cocoa
import CryptoKit
import os

// MARK: - 背景
//
// OneDrive などクラウド同期 (File Provider) の場所にある書類を編集していると、
// 自動保存の直後にカーソル位置が先頭へ飛び、Undo も効かなくなる。
//
// autosavesInPlace の NSDocument は、ファイルプレゼンタとして変更通知
// (presentedItemDidChange) を受けると、ディスク上の更新日時を自分の
// fileModificationDate と比べ、書類が編集済みでなければ黙って
// revert(toContentsOf:ofType:) で読み直す。自動保存の直後は編集済みでない状態
// なので、同期クライアントが保存直後のファイルに触れて (アップロード後の
// 書き戻し・属性やファイル ID の付け替えなど) 更新日時が変わると、この
// 黙った読み直しが走る。読み直しは read(from:) で textStorage を丸ごと
// 差し替えるので選択範囲は先頭に潰れ、NSDocument は Undo スタックも捨てる。
//
// 対策:
//   1. 自分が最後に読み書きした内容 (サイズ + SHA-256) を記録しておき、
//      変更通知が来てもディスクの内容がそれと同じなら読み直さない
//      (fileModificationDate だけディスクに合わせる。合わせないと次の保存で
//       「ほかのアプリケーションで変更されました」の警告になる)。
//   2. それでも revert に来た場合 (別経路の検出) も同じ照合で読み直しを省く。
//   3. 内容が本当に違って読み直すときは、選択範囲とスクロール位置を保つ。
//
// 診断ログ: subsystem `jp.co.artman21.Jedit`, category `externalChange`。
//   /usr/bin/log show --last 30m --info --debug \
//     --predicate 'subsystem == "jp.co.artman21.Jedit" AND category == "externalChange"'

/// 書類ファイルのディスク上の内容の要約
struct DiskContentSnapshot: Sendable {
    let size: Int
    let digest: Data
    /// 記録時点 (または内容が同じと確かめた時点) のディスク上の更新日時
    var modificationDate: Date?

    func hasSameContent(as other: DiskContentSnapshot) -> Bool {
        size == other.size && digest == other.digest
    }
}

extension Document {

    nonisolated static let externalChangeLog = Logger(subsystem: "jp.co.artman21.Jedit", category: "externalChange")

    // MARK: - Snapshot

    /// ディスク上の内容の要約を作る。読めなければ nil。
    /// パッケージ (RTFD) は中のファイルを相対パス順に連結してハッシュする。
    nonisolated static func makeDiskContentSnapshot(of url: URL) -> DiskContentSnapshot? {
        let values = try? url.resourceValues(forKeys: [.isDirectoryKey])
        if values?.isDirectory == true {
            guard let enumerator = FileManager.default.enumerator(
                at: url, includingPropertiesForKeys: [.isRegularFileKey], options: []) else { return nil }
            var files: [(String, URL)] = []
            let basePath = url.standardizedFileURL.path
            for case let fileURL as URL in enumerator {
                guard (try? fileURL.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true else { continue }
                let relative = String(fileURL.standardizedFileURL.path.dropFirst(basePath.count))
                files.append((relative, fileURL))
            }
            files.sort { $0.0 < $1.0 }
            var hasher = SHA256()
            var total = 0
            for (relative, fileURL) in files {
                guard let data = try? Data(contentsOf: fileURL, options: .mappedIfSafe) else { return nil }
                hasher.update(data: Data(relative.utf8))
                hasher.update(data: data)
                total += data.count
            }
            return DiskContentSnapshot(size: total, digest: Data(hasher.finalize()),
                                       modificationDate: diskModificationDate(of: url))
        }
        guard let data = try? Data(contentsOf: url, options: .mappedIfSafe) else { return nil }
        return DiskContentSnapshot(size: data.count, digest: Data(SHA256.hash(data: data)),
                                   modificationDate: diskModificationDate(of: url))
    }

    /// いまディスクにある内容を「自分が最後に読み書きした内容」として記録する
    nonisolated func recordDiskContentSnapshot(of url: URL, reason: StaticString) {
        let snapshot = Self.makeDiskContentSnapshot(of: url)
        diskContentSnapshotLock.withLock { $0 = snapshot }
        Self.externalChangeLog.debug("snapshot recorded (\(String(describing: reason), privacy: .public)): size=\(snapshot?.size ?? -1) \(url.lastPathComponent, privacy: .private)")
    }

    nonisolated func recordDiskContentSnapshotInBackground(of url: URL, reason: StaticString) {
        DispatchQueue.global(qos: .utility).async { [weak self] in
            self?.recordDiskContentSnapshot(of: url, reason: reason)
        }
    }

    /// ディスク上の内容が最後に記録した内容と同じか。
    /// サイズが違えばハッシュは計算しない (クラウド上だけの未ダウンロードの
    /// ファイルを読みに行かないためにも、まずサイズで弾く)。
    /// 同じだった場合は、記録している更新日時をディスクの値に進める。
    nonisolated func diskContentMatchesLastSnapshot(at url: URL) -> Bool {
        guard let recorded = diskContentSnapshotLock.withLock({ $0 }) else { return false }
        var freshURL = url
        freshURL.removeAllCachedResourceValues()
        let values = try? freshURL.resourceValues(forKeys: [.isDirectoryKey, .fileSizeKey])
        if values?.isDirectory != true, let size = values?.fileSize, size != recorded.size {
            return false
        }
        guard let current = Self.makeDiskContentSnapshot(of: url),
              current.hasSameContent(as: recorded) else { return false }
        diskContentSnapshotLock.withLock { $0?.modificationDate = current.modificationDate }
        return true
    }

    /// ディスク上の更新日時とサイズが、最後に記録・確認した時点から変わっていないか
    /// (内容を読まずに済む早道。読むとそれ自体がファイルの変更通知を誘発しうるため、
    ///  変化のない通知では読まない)。
    nonisolated func diskStatUnchangedSinceLastSnapshot(at url: URL) -> Bool {
        guard let recorded = diskContentSnapshotLock.withLock({ $0 }),
              let recordedDate = recorded.modificationDate else { return false }
        var freshURL = url
        freshURL.removeAllCachedResourceValues()
        let values = try? freshURL.resourceValues(forKeys: [.isDirectoryKey, .fileSizeKey, .contentModificationDateKey])
        guard let date = values?.contentModificationDate, date == recordedDate else { return false }
        if values?.isDirectory != true {
            return values?.fileSize == recorded.size
        }
        return true
    }

    nonisolated static func diskModificationDate(of url: URL) -> Date? {
        var url = url
        url.removeAllCachedResourceValues()
        return (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
    }

    /// ログ用: ファイル ID (inode 相当)。変わっていればファイルが置き換えられた
    nonisolated static func fileIdentifierDescription(of url: URL) -> String {
        guard let id = (try? url.resourceValues(forKeys: [.fileResourceIdentifierKey]))?.fileResourceIdentifier else {
            return "nil"
        }
        return String(describing: id)
    }

    // MARK: - NSFilePresenter

    override nonisolated func presentedItemDidChange() {
        guard let url = presentedItemURL else {
            super.presentedItemDidChange()
            return
        }

        // 日時もサイズも前回確認時のまま = 変化なし。NSDocument も何もしないので任せる。
        // ここで内容を読まないこと (読むとそれが新たな変更通知を呼び、通知が止まらなくなる)。
        if diskStatUnchangedSinceLastSnapshot(at: url) {
            Self.externalChangeLog.debug("presentedItemDidChange: no change in date/size")
            super.presentedItemDidChange()
            return
        }

        // 自分のプレゼンタ越しに協調読み込みして、書き込み中の中途半端な状態を読まない
        var matches = false
        var diskDate: Date?
        var coordinationError: NSError?
        NSFileCoordinator(filePresenter: self).coordinate(readingItemAt: url, options: [], error: &coordinationError) { readURL in
            diskDate = Self.diskModificationDate(of: readURL)
            matches = diskContentMatchesLastSnapshot(at: readURL)
        }
        let fileID = Self.fileIdentifierDescription(of: url)

        if coordinationError == nil, matches {
            Self.externalChangeLog.info("presentedItemDidChange: content unchanged, revert skipped. diskDate=\(String(describing: diskDate), privacy: .public) fileID=\(fileID, privacy: .public) \(url.lastPathComponent, privacy: .private)")
            // 更新日時だけ変わった。次回保存時の競合検出 (「ほかのアプリケーションで
            // 変更されました」) に引っかからないよう、記録している日時をディスクに合わせる。
            if let diskDate = diskDate {
                DispatchQueue.main.async { [weak self] in
                    guard let self = self else { return }
                    let old = self.fileModificationDate
                    self.fileModificationDate = diskDate
                    Self.externalChangeLog.info("fileModificationDate synced: \(String(describing: old), privacy: .public) -> \(String(describing: diskDate), privacy: .public)")
                }
            }
            return
        }

        Self.externalChangeLog.info("presentedItemDidChange: content differs or unknown (coordErr=\(String(describing: coordinationError), privacy: .public)), passing to NSDocument. diskDate=\(String(describing: diskDate), privacy: .public) fileID=\(fileID, privacy: .public) \(url.lastPathComponent, privacy: .private)")
        super.presentedItemDidChange()
    }

    override nonisolated func presentedItemDidMove(to newURL: URL) {
        Self.externalChangeLog.info("presentedItemDidMove: -> \(newURL.lastPathComponent, privacy: .private) fileID=\(Self.fileIdentifierDescription(of: newURL), privacy: .public)")
        super.presentedItemDidMove(to: newURL)
    }

    // MARK: - Revert

    override func revert(toContentsOf url: URL, ofType typeName: String) throws {
        let isOwnFile = fileURL.map { $0.standardizedFileURL == url.standardizedFileURL } ?? false
        let edited = isDocumentEdited
        let unautosaved = hasUnautosavedChanges
        Self.externalChangeLog.info("revert(toContentsOf:) called. ownFile=\(isOwnFile) edited=\(edited) unautosaved=\(unautosaved) internal=\(self.isPerformingInternalRevert) recordedDate=\(String(describing: self.fileModificationDate), privacy: .public) diskDate=\(String(describing: Self.diskModificationDate(of: url)), privacy: .public) fileID=\(Self.fileIdentifierDescription(of: url), privacy: .public)")
        Self.externalChangeLog.debug("revert caller:\n\(Thread.callStackSymbols.prefix(14).joined(separator: "\n"), privacy: .public)")

        // 編集のない書類を、自分が最後に読み書きしたのと同じ内容で読み直すのは
        // 何も変えない (= 選択範囲と Undo を失うだけ) ので省く。
        // 版の復元 (別 URL) や、保存処理が書類状態の組み直しのために行う読み直しは対象外。
        if isOwnFile, !edited, !unautosaved, !isPerformingInternalRevert,
           diskContentMatchesLastSnapshot(at: url) {
            if let diskDate = Self.diskModificationDate(of: url) {
                fileModificationDate = diskDate
            }
            Self.externalChangeLog.info("revert skipped: disk content is identical to the last read/written content")
            return
        }

        // 本当に内容が変わっていて読み直す場合でも、選択範囲とスクロール位置は保つ
        let saved = captureViewStateForRevert()
        try super.revert(toContentsOf: url, ofType: typeName)
        restoreViewStateAfterRevert(saved)
    }

    // MARK: - Selection / scroll preservation

    private struct PaneViewState {
        weak var textView: NSTextView?
        let selectedRanges: [NSRange]
        weak var clipView: NSClipView?
        let scrollOrigin: NSPoint?
    }

    private func captureViewStateForRevert() -> [PaneViewState] {
        var states: [PaneViewState] = []
        for case let wc as EditorWindowController in windowControllers {
            let panes: [([NSTextView], NSScrollView?)] = [
                (wc.textViews1, wc.scrollView1),
                (wc.textViews2, wc.scrollView2),
            ]
            for (textViews, scrollView) in panes {
                guard let textView = textViews.first else { continue }
                let clip = scrollView?.contentView
                states.append(PaneViewState(
                    textView: textView,
                    selectedRanges: textView.selectedRanges.map { $0.rangeValue },
                    clipView: clip,
                    scrollOrigin: clip?.bounds.origin))
            }
        }
        return states
    }

    private func restoreViewStateAfterRevert(_ states: [PaneViewState]) {
        let length = textStorage.length
        for state in states {
            guard let textView = state.textView, textView.textStorage === textStorage else { continue }
            let clamped = state.selectedRanges.map { range -> NSValue in
                let location = min(range.location, length)
                let rangeLength = min(range.length, length - location)
                return NSValue(range: NSRange(location: location, length: rangeLength))
            }
            if !clamped.isEmpty {
                textView.setSelectedRanges(clamped, affinity: .downstream, stillSelecting: false)
            }
        }
        // 全文差し替え直後はレイアウトが推定値なので、スクロール位置は次の runloop で戻す
        DispatchQueue.main.async {
            for state in states {
                guard let clip = state.clipView, let origin = state.scrollOrigin,
                      let scrollView = clip.enclosingScrollView else { continue }
                clip.scroll(to: origin)
                scrollView.reflectScrolledClipView(clip)
            }
        }
    }
}
