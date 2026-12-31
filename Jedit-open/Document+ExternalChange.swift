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
// 外の変更と自分の変更がぶつかったとき:
//   4. ほかの書き手が協調書き込みをすると、NSDocument は未保存の入力があっても、
//      たずねずに読み直す (macOS 27.3 で確認)。.forReplacing とオプションなしでは
//      書き終えたあとで入力をバージョンに書き出してから、.forMerging では書く前に
//      savePresentedItemChanges で書類のファイルに保存してから読み直す。後者は入力が
//      バージョンにも残らない。そこで、この読み直しを revert(toContentsOf:) で止め、
//      どちらを残すかをたずねる。選ばなかったほうはバージョンに残す。
//   5. 上書き保存は AppKit の安全保存を使わない (Document.writeSafely) ので、外の変更を
//      「このまま保存」で上書きしても、AppKit は外の変更をバージョンに残さない。
//      上書きの直前に、ディスクの内容が最後に読み書きした内容と違えば自分で残す。
//   6. 自動保存は入力の数秒後に済むので、未保存の入力があるかだけでは、保存したばかりの編集を
//      守れない。iCloud で 2 つの端末が同時に編集すると、保存の約 10 秒後に、こちらの編集を
//      知らない相手の内容が届き、黙って読み直していた (利用者の報告)。最近保存した編集が
//      届いた内容に入っているかを確かめ (SavedEditHistory)、入っていなければ 4 と同じくたずねる。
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

    nonisolated func hasSameContent(as other: DiskContentSnapshot) -> Bool {
        size == other.size && digest == other.digest
    }
}

/// ほかの書き手の協調書き込みの間と、そのあとの読み直しまでの状態
struct CoordinatedWriteState: Sendable {
    /// ほかの書き手に渡している
    var isWriterActive = false
    /// 渡している間に、書き手のために未保存の変更をファイルに保存した
    var savedChangesForWriter = false
    /// 書き手がファイルを変えたので、このあと NSDocument が読み直す
    var expectsReload = false
    /// 読み直す前に、NSDocument が未保存の変更をバージョンに書き出した
    var preservedChanges = false
}

/// どちらの内容を残すかをたずねている間の状態
struct ExternalChangeQuestion {
    /// 自分の変更内容は、もうバージョンに残っている
    var changesArePreserved: Bool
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
                    self.forgetExpectedReload()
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

    override nonisolated func relinquishPresentedItem(toWriter writer: @escaping @Sendable ((@Sendable () -> Void)?) -> Void) {
        super.relinquishPresentedItem(toWriter: { [weak self] reacquirer in
            self?.coordinatedWriteLock.withLock { $0 = CoordinatedWriteState(isWriterActive: true) }
            writer { [weak self] in
                if let self {
                    // 何も書かれていなければ、NSDocument も読み直さない
                    let changed = self.presentedItemURL.map { !self.diskStatUnchangedSinceLastSnapshot(at: $0) } ?? false
                    self.coordinatedWriteLock.withLock {
                        $0.isWriterActive = false
                        $0.expectsReload = changed
                    }
                }
                reacquirer?()
            }
        })
    }

    /// 書類を書き終えたときに呼ぶ
    nonisolated func noteDocumentWritten(for saveOperation: NSDocument.SaveOperationType) {
        coordinatedWriteLock.withLock {
            if saveOperation == .autosaveElsewhereOperation {
                if $0.expectsReload { $0.preservedChanges = true }
            } else if $0.isWriterActive {
                $0.savedChangesForWriter = true
            } else {
                $0.expectsReload = false
            }
        }
    }

    /// 読み直しは来ない (内容が同じ、または利用者が自分で戻す)
    nonisolated func forgetExpectedReload() {
        coordinatedWriteLock.withLock { $0 = CoordinatedWriteState(isWriterActive: $0.isWriterActive) }
    }

    override nonisolated func presentedItemDidMove(to newURL: URL) {
        Self.externalChangeLog.info("presentedItemDidMove: -> \(newURL.lastPathComponent, privacy: .private) fileID=\(Self.fileIdentifierDescription(of: newURL), privacy: .public)")
        super.presentedItemDidMove(to: newURL)
    }

    // MARK: - Revert

    override func revertToSaved(_ sender: Any?) {
        forgetExpectedReload()
        super.revertToSaved(sender)
    }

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

        if isOwnFile, !isPerformingInternalRevert {
            // たずねている間にまた書き換えられた。答えたときに、そのときのファイルの内容を使う。
            if externalChangeQuestion != nil {
                // ファイルごと置き換えられると、先に残したバージョンはたどれなくなることがあるので、残し直す
                externalChangeQuestion?.changesArePreserved = false
                return
            }

            let state = coordinatedWriteLock.withLock { state in
                defer { state = CoordinatedWriteState(isWriterActive: state.isWriterActive) }
                return state
            }
            let isComposing = editorTextViews.contains { $0.hasMarkedText() }
            if state.expectsReload, edited || state.savedChangesForWriter || isComposing {
                if diskContentMatchesLastSnapshot(at: url) {
                    // 日時などが変わっただけ。変更は未保存のまま残し、次の保存で警告されないようにする。
                    if let diskDate = Self.diskModificationDate(of: url) { fileModificationDate = diskDate }
                    Self.externalChangeLog.info("revert skipped: unsaved changes are kept, disk content is unchanged")
                    return
                }
                askWhichContentToKeep(changesArePreserved: state.preservedChanges && !isComposing)
                return
            }
            // 保存済みの編集が、届いた内容に入っていない。版の復元など、自分で行う読み直しではたずねない。
            let savedEdits = savedEditsLock.withLock { $0 }
            if state.expectsReload, savedEdits.hasRecentEdits {
                if savedEdits.isMissingSavedEdits(at: url) {
                    Self.externalChangeLog.info("saved edits are missing in the new content, asking")
                    askWhichContentToKeep(changesArePreserved: false)
                    return
                }
                preserveOwnContentBeforeReloading(of: url, ofType: typeName)
            }
        }

        // 本当に内容が変わっていて読み直す場合でも、選択範囲とスクロール位置は保つ
        let restoreViewState = captureViewStateForRevert()
        isReloadingMarkdownSource = isMarkdownSource
        defer { isReloadingMarkdownSource = false }
        try super.revert(toContentsOf: url, ofType: typeName)
        // Markdown の本文は、読み込みでは仮の空白だけが入り、開くときはウインドウを出してから整形する
        renderMarkdownFromSource()
        restoreViewState()
    }

    // MARK: - どちらの内容を残すか

    private var editorTextViews: [NSTextView] {
        windowControllers.compactMap { $0 as? EditorWindowController }
            .flatMap { wc in (0...1).flatMap { wc.paneContents($0)?.textViews ?? [] } }
    }

    private func askWhichContentToKeep(changesArePreserved: Bool) {
        // 変換途中の文字は、確定して自分の変更内容に含める
        for textView in editorTextViews where textView.hasMarkedText() {
            textView.unmarkText()
            textView.inputContext?.discardMarkedText()
        }
        externalChangeQuestion = ExternalChangeQuestion(changesArePreserved: changesArePreserved)
        // 書き手のために保存していたときも、答えるまでは未保存として扱う
        updateChangeCount(.changeDone)
        presentExternalChangeQuestion()
    }

    private func presentExternalChangeQuestion() {
        let alert = NSAlert()
        alert.messageText = String(format: "The document “%@” was changed by another app or device.".localized, displayName)
        alert.informativeText = "The new version doesn’t include the changes you made here. Choose which version to keep. The other version will be kept in the document’s version history.".localized
        alert.addButton(withTitle: "Keep My Changes".localized)
        alert.addButton(withTitle: "Use the New Version".localized)
        runExternalChangeAlert(alert) { [weak self] response in
            if response == .alertFirstButtonReturn { self?.keepOwnChanges() } else { self?.useExternalChange() }
        }
    }

    private func runExternalChangeAlert(_ alert: NSAlert, completion: @escaping (NSApplication.ModalResponse) -> Void) {
        if let window = windowForSheet {
            alert.beginSheetModal(for: window, completionHandler: completion)
        } else {
            completion(alert.runModal())
        }
    }

    /// 自分の変更内容で上書きする。外の変更は、書き込む直前にバージョンに残す。
    private func keepOwnChanges() {
        externalChangeQuestion = nil
        guard let url = fileURL else { return }
        resolveAnsweredConflicts(of: url)
        // 残すと答えた内容は、次の保存から数え直す
        savedEditsLock.withLock { $0.removeAll() }
        let recordedDate = fileModificationDate
        // 利用者はもう答えたので、NSDocument に同じことをたずねさせない
        fileModificationDate = Self.diskModificationDate(of: url)
        isKeepingOwnChanges = true
        autosave(withImplicitCancellability: false) { [weak self] error in
            self?.isKeepingOwnChanges = false
            self?.allowsOverwritingUnpreservedChange = false
            guard let self, let error else { return }
            self.fileModificationDate = recordedDate
            self.presentSaveError(error)
        }
    }

    /// 外の変更をバージョンに残せないまま、自分の変更内容で上書きする
    fileprivate func overwriteWithoutPreserving() {
        allowsOverwritingUnpreservedChange = true
        keepOwnChanges()
    }

    private func presentSaveError(_ error: Error) {
        guard let window = windowForSheet else {
            presentError(error)
            return
        }
        presentError(error, modalFor: window, delegate: nil, didPresent: nil, contextInfo: nil)
    }

    /// 新しい内容に読み直す。自分の変更内容は、先にバージョンに残す。
    private func useExternalChange() {
        guard let url = fileURL, let typeName = fileType else {
            externalChangeQuestion = nil
            return
        }
        if externalChangeQuestion?.changesArePreserved != true {
            do {
                try preserveOwnChanges(of: url, ofType: typeName)
            } catch {
                Self.externalChangeLog.error("own changes could not be preserved: \(String(describing: error), privacy: .public)")
                let alert = NSAlert()
                alert.messageText = "Your changes couldn’t be kept as a version.".localized
                alert.informativeText = "If you use the new version, your changes will be lost.".localized
                alert.addButton(withTitle: "Cancel".localized)
                alert.addButton(withTitle: "Use the New Version".localized).hasDestructiveAction = true
                runExternalChangeAlert(alert) { [weak self] response in
                    guard let self else { return }
                    if response == .alertFirstButtonReturn {
                        self.presentExternalChangeQuestion()
                    } else {
                        self.externalChangeQuestion?.changesArePreserved = true
                        self.useExternalChange()
                    }
                }
                return
            }
        }
        externalChangeQuestion = nil
        resolveAnsweredConflicts(of: url)
        isPerformingInternalRevert = true
        defer { isPerformingInternalRevert = false }
        do {
            var coordinationError: NSError?
            var result: Result<Void, Error> = .success(())
            NSFileCoordinator(filePresenter: self).coordinate(readingItemAt: url, options: [], error: &coordinationError) { readURL in
                result = Result { try self.revert(toContentsOf: readURL, ofType: typeName) }
            }
            if let coordinationError { throw coordinationError }
            try result.get()
            undoManager?.removeAllActions()
            updateChangeCount(.changeCleared)
        } catch {
            presentSaveError(error)
        }
    }

    /// 答えの出た 2 つの内容 (この Mac で最後に保存したものと、今のファイル) が、iCloud の競合のバージョンとしても
    /// 残っていれば、解決済みにする。残しておくと、iPad などで同じことをもう一度たずねる。ほかの内容の競合には触れない。
    private func resolveAnsweredConflicts(of url: URL) {
        guard let versions = NSFileVersion.unresolvedConflictVersionsOfItem(at: url), !versions.isEmpty else { return }
        let answered = [diskContentSnapshotLock.withLock { $0 }, Self.makeDiskContentSnapshot(of: url)].compactMap { $0 }
        for version in versions where version.hasLocalContents {
            guard let content = Self.makeDiskContentSnapshot(of: version.url),
                  answered.contains(where: { $0.hasSameContent(as: content) }) else { continue }
            version.isResolved = true
        }
    }

    // MARK: - バージョンに残す

    /// 自分の変更内容を、書類のファイルには書かずにバージョンに残す
    private func preserveOwnChanges(of url: URL, ofType typeName: String) throws {
        let folder = try FileManager.default.url(for: .itemReplacementDirectory, in: .userDomainMask,
                                                 appropriateFor: FileManager.default.temporaryDirectory, create: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let copy = folder.appendingPathComponent(url.lastPathComponent)
        try write(to: copy, ofType: typeName, for: .autosaveElsewhereOperation, originalContentsURL: nil)
        try NSFileVersion.addOfItem(at: url, withContentsOf: copy)
    }

    /// たずねずに読み直す前に、最近保存した編集を含む今の内容をバージョンに残す (見分け方が外れたときの保険)。
    /// 同じ内容のバージョンがあれば足さない。残せなくても、読み直しは続ける。
    private func preserveOwnContentBeforeReloading(of url: URL, ofType typeName: String) {
        // 同じ内容が残っているなら新しいほうにあるので、全部は読まない。
        let newest = (NSFileVersion.otherVersionsOfItem(at: url) ?? [])
            .sorted { ($0.modificationDate ?? .distantPast) > ($1.modificationDate ?? .distantPast) }.prefix(3)
        if let own = diskContentSnapshotLock.withLock({ $0 }), newest.contains(where: { version in
            version.hasLocalContents && Self.makeDiskContentSnapshot(of: version.url)?.hasSameContent(as: own) == true
        }) { return }
        do {
            try preserveOwnChanges(of: url, ofType: typeName)
            Self.externalChangeLog.info("own content preserved as a version before reloading")
        } catch {
            Self.externalChangeLog.error("own content could not be preserved before reloading: \(String(describing: error), privacy: .public)")
        }
    }

    /// 上書きしようとしているディスクの内容が、最後に読み書きした内容と違えば、バージョンに残す。
    /// 残せなければ、上書きしてよいかをたずねるエラーを投げる。違わなければ何もしない。
    nonisolated func preserveExternalChangeBeforeOverwriting(at url: URL) throws {
        // ふつうの保存では、日時とサイズを見るだけで済む
        guard diskContentSnapshotLock.withLock({ $0 }) != nil,
              !diskStatUnchangedSinceLastSnapshot(at: url),
              FileManager.default.fileExists(atPath: url.path),
              !diskContentMatchesLastSnapshot(at: url) else { return }
        do {
            try NSFileVersion.addOfItem(at: url, withContentsOf: url)
            Self.externalChangeLog.info("external change preserved as a version before overwriting \(url.lastPathComponent, privacy: .private)")
        } catch {
            Self.externalChangeLog.error("external change could not be preserved: \(String(describing: error), privacy: .public)")
            if MainActor.assumeIsolated({ self.allowsOverwritingUnpreservedChange }) { return }
            throw NSError(domain: NSCocoaErrorDomain, code: NSFileWriteUnknownError, userInfo: [
                NSLocalizedDescriptionKey: String(format: "The document “%@” was not saved.".localized, url.lastPathComponent),
                NSLocalizedRecoverySuggestionErrorKey: "The document was changed by another app or device, and that version couldn’t be kept. If you save, the other changes will be lost.".localized,
                NSLocalizedRecoveryOptionsErrorKey: ["Cancel".localized, "Save Anyway".localized],
                NSRecoveryAttempterErrorKey: OverwriteRecoveryAttempter(document: self),
                NSUnderlyingErrorKey: error,
            ])
        }
    }

    /// 開いてから (読み直してから) 最初に上書きする前に、ディスクの内容をバージョンに残す。
    /// 直接書き込むと、AppKit は上書きしたあとの内容しか残さず、開いたときの内容に戻せなくなる。
    /// 残せない場所 (バージョンに対応していないボリュームなど) でも、保存は続ける。
    nonisolated func preserveOriginalBeforeFirstOverwrite(at url: URL) {
        let isFirst = hasUnpreservedOriginalLock.withLock { value in
            defer { value = false }
            return value
        }
        guard isFirst, let current = Self.makeDiskContentSnapshot(of: url) else { return }
        // 前に編集したときの最後の内容として、もう残っていることが多い
        let newest = NSFileVersion.otherVersionsOfItem(at: url)?
            .max { ($0.modificationDate ?? .distantPast) < ($1.modificationDate ?? .distantPast) }
        if let newest, Self.makeDiskContentSnapshot(of: newest.url)?.hasSameContent(as: current) == true { return }
        do {
            try NSFileVersion.addOfItem(at: url, withContentsOf: url)
        } catch {
            Self.externalChangeLog.error("original content could not be preserved: \(String(describing: error), privacy: .public)")
        }
    }

    // MARK: - Selection / scroll preservation

    /// 読み直す前の選択範囲と、見えている先頭の行を控え、読み直したあとに戻す処理を返す
    private func captureViewStateForRevert() -> () -> Void {
        var restorers: [() -> Void] = []
        for case let wc as EditorWindowController in windowControllers {
            let anchors = wc.captureViewAnchors()
            restorers.append { [weak wc] in wc?.restoreViewAnchors(anchors) }
        }
        return { restorers.forEach { $0() } }
    }
}

/// 外の変更をバージョンに残せなかったときのエラーで、「残さずに保存」を選べるようにする
private final class OverwriteRecoveryAttempter: NSObject {
    private nonisolated(unsafe) weak var document: Document?

    nonisolated init(document: Document) {
        self.document = document
    }

    /// true を返すと、NSDocument は書き込まずに保存できたものとして扱い、「変更なし」にする (macOS 27.3 で確認)。
    /// そのため失敗のままにして、このあと自分で保存し直す。
    override func attemptRecovery(fromError error: Error, optionIndex recoveryOptionIndex: Int) -> Bool {
        if recoveryOptionIndex == 1 {
            DispatchQueue.main.async { [weak document] in document?.overwriteWithoutPreserving() }
        }
        return false
    }

    override func attemptRecovery(fromError error: Error, optionIndex recoveryOptionIndex: Int, delegate: Any?,
                                  didRecoverSelector: Selector?, contextInfo: UnsafeMutableRawPointer?) {
        let recovered = attemptRecovery(fromError: error, optionIndex: recoveryOptionIndex)
        guard let delegate = delegate as? NSObject, let didRecoverSelector,
              let implementation = delegate.method(for: didRecoverSelector) else { return }
        typealias DidRecover = @convention(c) (NSObject, Selector, ObjCBool, UnsafeMutableRawPointer?) -> Void
        unsafeBitCast(implementation, to: DidRecover.self)(delegate, didRecoverSelector, ObjCBool(recovered), contextInfo)
    }
}
