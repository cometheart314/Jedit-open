//
//  Document+MarkdownImageAccess.swift
//  Jedit-open
//
//  Markdown 書類の描画と、読めないローカル画像のフォルダへのアクセスをたずねる帯。
//
//  App Sandbox では開いた書類しか読めないので、Markdown が相対パスで指す画像
//  (Obsidian の assets フォルダなど) は表示できない。読めなかった画像があれば
//  ツールバーの下に帯を出し、フォルダを選んでもらう (LocalImageFolderAccess)。
//  許可されたら、開いている Markdown 書類を描き直す。
//

import AppKit

// MARK: - Document

extension Document {

    /// 原本の Markdown を描いて textStorage に入れる。
    /// リモート画像は非同期に読み込み、全部そろったらキャッシュ済みの画像で描き直す
    /// (NSTextTable のレイアウトを確定させるため)。
    func renderMarkdownFromSource() {
        guard isMarkdownDocument, let markdownText = originalMarkdownText else { return }
        LocalImageFolderAccess.shared.startAccessingSavedFolders()

        let baseURL = fileURL?.deletingLastPathComponent()
        let attributedString = MarkdownParser.attributedString(from: markdownText, baseURL: baseURL)
        textStorage.setAttributedString(attributedString)
        markdownSourceAwaitingRender = nil
        markdownDidRender()

        MarkdownParser.loadRemoteImages(in: textStorage) { [weak self] in
            guard let self = self,
                  let markdownText = self.originalMarkdownText else { return }
            // ユーザがこの非同期読み込みを待っている間に編集を始めていた場合、
            // 原本 markdown で textStorage を上書きすると編集内容が消える。
            // isDocumentEdited が立っていたら再パースをスキップして編集を保護する。
            // (初期ロード中の changeDone は scheduleFinishInitialLoading の
            //  changeCleared でリセットされるため、画像読み込み完了時点で
            //  isDocumentEdited=true ならユーザの実編集とみなしてよい)
            guard !self.isDocumentEdited else { return }
            let baseURL = self.fileURL?.deletingLastPathComponent()
            let refreshed = MarkdownParser.attributedString(from: markdownText, baseURL: baseURL)
            self.textStorage.setAttributedString(refreshed)
            self.markdownDidRender()
            // 2回目のパースではキャッシュ済み画像が直接挿入されるため
            // loadRemoteImagesは不要（プレースホルダーが存在しない）
        }
    }

    /// Markdown を描いたあとに呼ぶ。帯の表示を更新し、フォルダの許可を待つ
    func markdownDidRender() {
        if !isObservingImageFolderAccess {
            isObservingImageFolderAccess = true
            NotificationCenter.default.addObserver(self,
                                                   selector: #selector(imageFolderAccessDidChange(_:)),
                                                   name: LocalImageFolderAccess.didChangeNotification,
                                                   object: nil)
        }
        updateImageFolderAccessBars()
    }

    /// 読めなかったローカル画像のうち、許可されたフォルダの外にあるもの
    var unreadableMarkdownImageURLs: [URL] {
        guard isMarkdownDocument else { return [] }
        return LocalImageFolderAccess.shared.uncoveredURLs(
            MarkdownParser.missingLocalImageURLs(in: textStorage))
    }

    /// すべてのウインドウの帯を、いまの状態に合わせて出す・消す
    func updateImageFolderAccessBars() {
        let urls = imageFolderAccessBarDismissed ? [] : unreadableMarkdownImageURLs
        for windowController in windowControllers {
            (windowController as? EditorWindowController)?.updateImageFolderAccessBar(imageURLs: urls)
        }
    }

    /// フォルダが許可された。読めなかった画像があれば描き直す
    @objc private func imageFolderAccessDidChange(_ notification: Notification) {
        guard isMarkdownDocument,
              !MarkdownParser.missingLocalImageURLs(in: textStorage).isEmpty else { return }
        // 編集を始めていたら原本で上書きしない (帯だけ更新する)
        guard !isDocumentEdited else {
            updateImageFolderAccessBars()
            return
        }
        renderMarkdownFromSource()
    }
}

// MARK: - EditorWindowController

extension EditorWindowController {

    /// 読めない画像があれば帯を出し、なければ消す
    func updateImageFolderAccessBar(imageURLs: [URL]) {
        guard let window = window else { return }
        let existingIndex = window.titlebarAccessoryViewControllers.firstIndex {
            $0 is ImageFolderAccessBarController
        }
        if imageURLs.isEmpty {
            if let index = existingIndex {
                window.removeTitlebarAccessoryViewController(at: index)
            }
            return
        }
        guard existingIndex == nil else { return }

        let bar = ImageFolderAccessBarController()
        bar.onAllow = { [weak self] in
            self?.requestImageFolderAccess()
        }
        bar.onClose = { [weak self] in
            guard let document = self?.textDocument else { return }
            document.imageFolderAccessBarDismissed = true
            document.updateImageFolderAccessBars()
        }
        window.addTitlebarAccessoryViewController(bar)
    }

    private func requestImageFolderAccess() {
        guard let document = textDocument else { return }
        let urls = document.unreadableMarkdownImageURLs
        guard !urls.isEmpty else { return }
        // 許可されると didChangeNotification で書類が描き直し、帯も消える
        LocalImageFolderAccess.shared.requestAccess(for: urls,
                                                    documentURL: document.fileURL,
                                                    window: window)
    }
}

// MARK: - 帯

/// ツールバーの下に出す「画像のフォルダへのアクセスを許可」の帯。
/// ツールバーやルーラーに紛れないよう、薄い黄色の地に注意のアイコンで目立たせる。
final class ImageFolderAccessBarController: NSTitlebarAccessoryViewController {

    var onAllow: (() -> Void)?
    var onClose: (() -> Void)?

    override func loadView() {
        let icon = NSImageView()
        icon.image = NSImage(systemSymbolName: "exclamationmark.triangle.fill", accessibilityDescription: nil)
        icon.contentTintColor = .systemOrange
        icon.setContentHuggingPriority(.required, for: .horizontal)

        let label = NSTextField(labelWithString:
            "Images in this document can't be shown because there is no permission to read their folder.".localized)
        label.font = NSFont.systemFont(ofSize: NSFont.systemFontSize)
        label.textColor = .labelColor
        label.lineBreakMode = .byTruncatingTail
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        label.setContentHuggingPriority(.defaultLow, for: .horizontal)

        let allowButton = NSButton(title: "Allow Access…".localized, target: self, action: #selector(allowClicked(_:)))
        allowButton.bezelStyle = .push
        allowButton.bezelColor = .controlAccentColor
        allowButton.setContentCompressionResistancePriority(.required, for: .horizontal)
        allowButton.setContentHuggingPriority(.required, for: .horizontal)

        let closeButton = NSButton(image: NSImage(systemSymbolName: "xmark", accessibilityDescription: "Close".localized) ?? NSImage(),
                                   target: self, action: #selector(closeClicked(_:)))
        closeButton.isBordered = false
        closeButton.contentTintColor = .secondaryLabelColor
        closeButton.toolTip = "Close".localized
        closeButton.setContentHuggingPriority(.required, for: .horizontal)

        let stack = NSStackView(views: [icon, label, allowButton, closeButton])
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = 8
        stack.edgeInsets = NSEdgeInsets(top: 0, left: 12, bottom: 0, right: 10)
        stack.translatesAutoresizingMaskIntoConstraints = false

        let bar = ImageFolderAccessBarView(frame: NSRect(x: 0, y: 0, width: 480, height: 38))
        bar.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: bar.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: bar.trailingAnchor),
            stack.topAnchor.constraint(equalTo: bar.topAnchor),
            stack.bottomAnchor.constraint(equalTo: bar.bottomAnchor),
        ])
        view = bar

        layoutAttribute = .bottom
    }

    @objc private func allowClicked(_ sender: Any?) {
        onAllow?()
    }

    @objc private func closeClicked(_ sender: Any?) {
        onClose?()
    }
}

/// 帯の地。薄い黄色で塗り、下に区切り線を引く
private final class ImageFolderAccessBarView: NSView {

    override func draw(_ dirtyRect: NSRect) {
        NSColor.systemYellow.withAlphaComponent(0.22).setFill()
        bounds.fill()
        NSColor.separatorColor.setFill()
        NSRect(x: 0, y: isFlipped ? bounds.maxY - 1 : 0, width: bounds.width, height: 1).fill()
    }
}
