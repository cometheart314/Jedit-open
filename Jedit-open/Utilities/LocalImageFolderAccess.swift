//
//  LocalImageFolderAccess.swift
//  Jedit-open
//
//  Markdown の画像を読むために、ユーザーが許可したフォルダを覚えておく。
//
//  App Sandbox では、開いた書類そのものしか読めない。Obsidian などの Markdown は
//  隣の assets フォルダの画像を相対パスで指すので、そのままでは画像を表示できない。
//  一度 NSOpenPanel でフォルダを選んでもらい、セキュリティスコープ付きブックマークとして
//  保存しておく。アプリの起動中は、保存したフォルダへのアクセスを開いたままにする。
//

import AppKit

final class LocalImageFolderAccess {

    static let shared = LocalImageFolderAccess()

    /// フォルダへのアクセスが増えたときに送る。Markdown 書類はこれを受けて描き直す。
    static let didChangeNotification = Notification.Name("LocalImageFolderAccessDidChange")

    private let defaultsKey = "MarkdownImageFolderBookmarks"

    /// 許可されたフォルダ (startAccessingSecurityScopedResource() 済み) と、保存するブックマーク
    private var entries: [(url: URL, bookmark: Data)] = []
    private var didStart = false

    private init() {}

    // MARK: - 保存したフォルダ

    /// 保存したフォルダへのアクセスを開く。何度呼んでもよい (2 回目からは何もしない)。
    /// 書類を開く (復元を含む) 前に呼ぶ。
    func startAccessingSavedFolders() {
        guard !didStart else { return }
        didStart = true

        let saved = UserDefaults.standard.array(forKey: defaultsKey) as? [Data] ?? []
        for bookmark in saved {
            var isStale = false
            guard let url = try? URL(resolvingBookmarkData: bookmark,
                                     options: [.withSecurityScope],
                                     relativeTo: nil,
                                     bookmarkDataIsStale: &isStale) else {
                // フォルダが消えた等。捨てる
                continue
            }
            guard url.startAccessingSecurityScopedResource() else { continue }
            let fresh = isStale ? try? url.bookmarkData(options: [.withSecurityScope],
                                                        includingResourceValuesForKeys: nil,
                                                        relativeTo: nil) : nil
            entries.append((url, fresh ?? bookmark))
        }
        if entries.map(\.bookmark) != saved {
            saveEntries()
        }
    }

    /// 許可されたフォルダ (設定の一覧に出す)
    var allowedFolders: [URL] {
        startAccessingSavedFolders()
        return entries.map(\.url)
    }

    /// フォルダの許可を取り消す (設定から)。開いている書類の表示は、開き直すまで変わらない
    func removeFolder(_ url: URL) {
        startAccessingSavedFolders()
        guard let index = entries.firstIndex(where: { $0.url == url }) else { return }
        entries[index].url.stopAccessingSecurityScopedResource()
        entries.remove(at: index)
        saveEntries()
    }

    private func saveEntries() {
        UserDefaults.standard.set(entries.map(\.bookmark), forKey: defaultsKey)
    }

    /// ファイルが、アクセスを許可されたフォルダのどれかの中にあるか
    func isCovered(_ fileURL: URL) -> Bool {
        startAccessingSavedFolders()
        let filePath = Self.comparablePath(fileURL)
        return entries.contains { entry in
            let folder = entry.url
            let folderPath = Self.comparablePath(folder)
            return filePath == folderPath || filePath.hasPrefix(folderPath.hasSuffix("/") ? folderPath : folderPath + "/")
        }
    }

    /// 許可されたフォルダの外にあるファイルだけを返す
    func uncoveredURLs(_ urls: [URL]) -> [URL] {
        return urls.filter { !isCovered($0) }
    }

    // MARK: - 許可をたずねる

    /// 許可してもらうフォルダ。書類のフォルダと画像のフォルダの共通の親。
    /// Obsidian なら書類のフォルダになる (assets/書類名/ だけを許可すると、同じフォルダの
    /// 他の書類でまたたずねることになる)。
    static func folderToAllow(imageURLs: [URL], documentURL: URL?) -> URL? {
        let documentFolder = documentURL.map { MarkdownParser.normalizedFileURL($0.deletingLastPathComponent()) }
        // ルートや /var のような浅いところになったら (パスの食い違いなど)、書類のフォルダにする
        guard let common = commonFolder(of: imageURLs + (documentURL.map { [$0] } ?? [])),
              common.pathComponents.count >= 3 else { return documentFolder }
        return common
    }

    /// 画像のフォルダを選ぶパネルを出し、選ばれたフォルダを保存してアクセスを開く。
    /// - Parameters:
    ///   - imageURLs: 読めなかった画像のファイル URL (設定から足すときは空)
    ///   - documentURL: 書類のファイル URL。書類のフォルダと画像のフォルダの共通の親を最初に見せる
    ///   - window: パネルをシートとして出すウインドウ
    ///   - completion: フォルダが許可されたら true
    func requestAccess(for imageURLs: [URL], documentURL: URL?, window: NSWindow?,
                       completion: ((Bool) -> Void)? = nil) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = false
        panel.prompt = "Allow Access".localized
        panel.message = "Choose the folder that contains the images (or a folder above it) to show them in Markdown documents.".localized
        // 書類と画像のフォルダの共通の親を開いておく。何も選ばずに「許可」を押すと
        // 表示中のフォルダが選ばれる (Obsidian なら書類のフォルダ。assets/書類名/ だけを
        // 許可すると、同じフォルダの他の書類でまたたずねることになる)
        if let folder = Self.folderToAllow(imageURLs: imageURLs, documentURL: documentURL) {
            panel.directoryURL = folder
        }

        let handle: (NSApplication.ModalResponse) -> Void = { [weak self] response in
            guard let self = self, response == .OK, let url = panel.url else {
                completion?(false)
                return
            }
            self.addFolder(url)
            completion?(true)
        }
        if let window = window {
            panel.beginSheetModal(for: window, completionHandler: handle)
        } else {
            handle(panel.runModal())
        }
    }

    /// NSOpenPanel で選ばれたフォルダを保存し、アクセスを開く
    private func addFolder(_ url: URL) {
        startAccessingSavedFolders()
        guard let bookmark = try? url.bookmarkData(options: [.withSecurityScope],
                                                   includingResourceValuesForKeys: nil,
                                                   relativeTo: nil) else { return }
        // 同じフォルダをもう一度選んだときは、新しいブックマークに置き換える
        if let index = entries.firstIndex(where: { Self.comparablePath($0.url) == Self.comparablePath(url) }) {
            entries[index].url.stopAccessingSecurityScopedResource()
            entries.remove(at: index)
        }

        // パネルで選んだ URL はこのまま読めるが、ブックマークの寿命と揃えるため
        // スコープも開いておく
        _ = url.startAccessingSecurityScopedResource()
        entries.append((url, bookmark))
        saveEntries()

        NotificationCenter.default.post(name: Self.didChangeNotification, object: self)
    }

    // MARK: - Helpers

    /// パスの比較用。Unicode の正規化 (Finder や iCloud のパスは NFD のことがある) と
    /// 大文字小文字 (APFS は既定で区別しない) の違いをならす
    private static func comparablePath(_ url: URL) -> String {
        return MarkdownParser.normalizedFileURL(url).path.precomposedStringWithCanonicalMapping.lowercased()
    }

    /// Finder でフォルダまでたどる道筋。例: 「iCloud Drive › Obsidian › Satoshi Vault › ざっくばらん」。
    /// iCloud のフォルダ以外はホームを ~ にしたパス。
    static func locationDescription(of folder: URL) -> String {
        let components = MarkdownParser.normalizedFileURL(folder).pathComponents
            .map { $0.precomposedStringWithCanonicalMapping }
        guard let index = components.firstIndex(of: "Mobile Documents"), index + 1 < components.count else {
            return (folder.path as NSString).abbreviatingWithTildeInPath.precomposedStringWithCanonicalMapping
        }
        // iCloud Drive: Mobile Documents/com~apple~CloudDocs/... か、
        // アプリのフォルダ Mobile Documents/iCloud~md~obsidian/Documents/...
        var names = ["iCloud Drive"]
        let container = components[index + 1]
        var rest = Array(components[(index + 2)...])
        if container != "com~apple~CloudDocs" {
            let containerPath = NSString.path(withComponents: Array(components[...(index + 1)]))
            let displayName = FileManager.default.displayName(atPath: containerPath)
            if displayName.contains("~") {
                let last = container.split(separator: "~").last.map(String.init) ?? container
                names.append(last.prefix(1).uppercased() + last.dropFirst())
            } else {
                names.append(displayName)
            }
            if rest.first == "Documents" { rest.removeFirst() }
        }
        return (names + rest).joined(separator: " › ")
    }

    /// ファイルの入ったフォルダの共通の親
    private static func commonFolder(of fileURLs: [URL]) -> URL? {
        let folders = fileURLs.map { MarkdownParser.normalizedFileURL($0.deletingLastPathComponent()) }
        guard var common = folders.first?.pathComponents else { return nil }
        for folder in folders.dropFirst() {
            let comps = folder.pathComponents
            var n = 0
            while n < common.count, n < comps.count, common[n] == comps[n] { n += 1 }
            common = Array(common.prefix(n))
        }
        guard !common.isEmpty else { return nil }
        // サンドボックスの中からは許可前のフォルダが見えない (fileExists も false) ので、
        // あるかどうかは確かめない。パネルは別プロセスなので、そのまま開ける
        return URL(fileURLWithPath: NSString.path(withComponents: common), isDirectory: true)
    }
}
