//
//  JeditDocumentController.swift
//  Jedit-open
//
//  Created by 松本慧 on 2025/12/25.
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

extension Notification.Name {
    /// 開いている書類のリスト (NSDocumentController.documents) が変化した時に投げる通知。
    /// NSDocumentController の KVO は信頼性が低い (内部の追加/削除経路によっては
    /// 発火しない) ため、addDocument/removeDocument のオーバーライドから明示的に
    /// 投げて、購読側 (例: 比較パネル) が確実に追従できるようにする。
    static let jeditDocumentsListChanged = Notification.Name("JeditDocumentsListChanged")

    /// 書類の編集ロック状態 (preventEditing) が変化した時に投げる通知。
    /// object に対象の Document を渡す。Prevent Editing メニュー切替や Finder
    /// ロックファイル検出で textView.isEditable を変えた直後に post し、
    /// 比較パネルなど別 UI に追従させるために使う。
    static let jeditDocumentEditableDidChange = Notification.Name("JeditDocumentEditableDidChange")
}

class JeditDocumentController: NSDocumentController {

    // MARK: - Properties

    /// キャンセル用に保持する現在表示中の Open パネル
    private(set) weak var currentOpenPanel: NSOpenPanel?

    /// ポップアップで選択されたプリセットインデックス（-1 = 未選択、-2 = Clipboard）
    private var selectedPresetIndex: Int = -1

    /// 起動処理が完了するまで openDocument を抑制するフラグ
    var suppressOpenPanel = true

    // MARK: - Document List Change Notification

    override func addDocument(_ document: NSDocument) {
        super.addDocument(document)
        NotificationCenter.default.post(name: .jeditDocumentsListChanged, object: self)

        // ディスク上のファイルから開かれた書類 (fileURL != nil) を Pro 版に通知する。
        // 新規空書類 (untitled) は fileURL == nil なので除外される。
        // ここは「開くたび 1 回・メインスレッド・read 完了後」を満たす唯一の地点。
        if document.fileURL != nil {
            FeatureProviderRegistry.shared.documentProvider?.documentDidOpen(document)
        }
    }

    override func removeDocument(_ document: NSDocument) {
        super.removeDocument(document)
        NotificationCenter.default.post(name: .jeditDocumentsListChanged, object: self)
    }

    // MARK: - Open Document Override

    override func openDocument(_ sender: Any?) {
        if suppressOpenPanel { return }
        if currentOpenPanel != nil { return }

        let openPanel = NSOpenPanel()
        openPanel.allowsMultipleSelection = true
        openPanel.canChooseDirectories = false
        openPanel.canChooseFiles = true

        // アクセサリビューに「New」ポップアップボタンと「Show Hidden Files」チェックボックスを設定
        openPanel.accessoryView = createNewDocumentAccessoryView()
        openPanel.isAccessoryViewDisclosed = true

        // ポップアップアクションから cancel できるようにパネルの参照を保持
        currentOpenPanel = openPanel
        selectedPresetIndex = -1

        // 非同期でパネルを表示（メニューバーをブロックしない）
        openPanel.begin { [weak self] response in
            guard let self = self else { return }

            // クリーンアップ
            self.currentOpenPanel = nil
            let presetIndex = self.selectedPresetIndex
            self.selectedPresetIndex = -1

            if presetIndex == -2 {
                // Clipboard から新規書類を作成
                (NSApp.delegate as? AppDelegate)?.newDocumentFromClipboard(nil)
            } else if presetIndex >= 0 {
                // プリセットから新規書類を作成
                let menuItem = NSMenuItem()
                menuItem.tag = presetIndex
                (NSApp.delegate as? AppDelegate)?.newDocumentWithPreset(menuItem)
            } else if response == .OK {
                // 選択されたファイルを開く
                for url in openPanel.urls {
                    self.openDocument(withContentsOf: url, display: true) { _, _, error in
                        if let error = error {
                            NSApp.presentError(error)
                        }
                    }
                }
            }
        }
    }

    // MARK: - Open Recent (Option+クリックで削除)

    override func openDocument(withContentsOf url: URL, display displayDocument: Bool, completionHandler: @escaping (NSDocument?, Bool, (any Error)?) -> Void) {
        // Option キーが押されている場合、ファイルを開かずに Recents から削除
        if NSEvent.modifierFlags.contains(.option) {
            removeFromRecents(url: url)
            completionHandler(nil, false, nil)
            return
        }
        super.openDocument(withContentsOf: url, display: displayDocument) { [weak self] document, alreadyOpen, error in
            // Open Recent から書類を開いた時、表示中のオープンパネルを閉じる
            if document != nil {
                self?.currentOpenPanel?.cancel(nil)
            }
            completionHandler(document, alreadyOpen, error)
        }
    }

    /// 指定 URL を Recent Documents から削除
    private func removeFromRecents(url: URL) {
        let currentURLs = recentDocumentURLs
        clearRecentDocuments(nil)
        // 逆順で再登録して順序を保持
        for recentURL in currentURLs.reversed() where recentURL != url {
            noteNewRecentDocumentURL(recentURL)
        }
    }

    // MARK: - Open Panel Override (State Restoration 用)

    override func runModalOpenPanel(_ openPanel: NSOpenPanel, forTypes types: [String]?) -> Int {
        // 起動時の自動呼び出しを抑制
        // macOS の State Restoration 完了ハンドラから非同期で呼ばれるケースに対応
        if suppressOpenPanel {
            return NSApplication.ModalResponse.cancel.rawValue
        }
        return super.runModalOpenPanel(openPanel, forTypes: types)
    }

    // MARK: - Accessory View

    /// 「New Document」ポップアップボタンと「Show Hidden Files」チェックボックスを含むアクセサリビューを作成
    private func createNewDocumentAccessoryView() -> NSView {
        // New Document ポップアップボタン
        let popupButton = NSPopUpButton(frame: .zero, pullsDown: true)
        popupButton.translatesAutoresizingMaskIntoConstraints = false
        popupButton.autoenablesItems = false
        populatePopupButton(popupButton)

        // Show Hidden Files チェックボックス
        let checkbox = NSButton(checkboxWithTitle: "Show Hidden Files".localized, target: self, action: #selector(showHiddenFilesToggled(_:)))
        checkbox.translatesAutoresizingMaskIntoConstraints = false

        // コンテナビュー
        let containerView = NSView(frame: NSRect(x: 0, y: 0, width: 400, height: 32))
        containerView.addSubview(popupButton)
        containerView.addSubview(checkbox)

        NSLayoutConstraint.activate([
            popupButton.centerYAnchor.constraint(equalTo: containerView.centerYAnchor),
            popupButton.leadingAnchor.constraint(equalTo: containerView.leadingAnchor, constant: 0),
            checkbox.centerYAnchor.constraint(equalTo: containerView.centerYAnchor),
            checkbox.leadingAnchor.constraint(equalTo: popupButton.trailingAnchor, constant: 16),
            containerView.heightAnchor.constraint(equalToConstant: 32),
        ])

        return containerView
    }

    /// pull-down ボタンにプリセット項目を追加
    private func populatePopupButton(_ popupButton: NSPopUpButton) {
        popupButton.removeAllItems()

        // pull-down ボタンの先頭項目はボタンタイトルとして表示される
        popupButton.addItem(withTitle: "New Document".localized)

        // プリセット項目を追加（個別に target/action を設定）
        let presets = DocumentPresetManager.shared.presets
        for (index, preset) in presets.enumerated() {
            let item = NSMenuItem(title: preset.displayName, action: #selector(openPanelNewDocumentSelected(_:)), keyEquivalent: "")
            item.tag = index
            item.target = self
            item.isEnabled = true
            popupButton.menu?.addItem(item)
        }

        // セパレータと Clipboard 項目
        popupButton.menu?.addItem(NSMenuItem.separator())
        let clipboardItem = NSMenuItem(
            title: "Clipboard".localized,
            action: #selector(openPanelNewDocumentSelected(_:)),
            keyEquivalent: ""
        )
        clipboardItem.tag = -2
        clipboardItem.target = self
        clipboardItem.isEnabled = true
        popupButton.menu?.addItem(clipboardItem)
    }

    // MARK: - Actions

    @objc private func showHiddenFilesToggled(_ sender: NSButton) {
        currentOpenPanel?.showsHiddenFiles = (sender.state == .on)
    }

    @objc private func openPanelNewDocumentSelected(_ sender: Any) {
        let tag: Int
        if let menuItem = sender as? NSMenuItem {
            tag = menuItem.tag
        } else if let popupButton = sender as? NSPopUpButton, let selectedItem = popupButton.selectedItem {
            tag = selectedItem.tag
        } else {
            return
        }
        selectedPresetIndex = tag
        currentOpenPanel?.cancel(self)
    }
}

// MARK: - Frontmost Document Lookup

extension NSApplication {
    /// 最前面の書類ウィンドウを返す。ユーティリティパネル (NSPanel) は無視する。
    /// 各パネル類に重複していた NSApp.orderedWindows の走査を共通化したもの。
    /// - Parameters:
    ///   - excluded: 除外するウィンドウ（呼び出し元の自パネルや、閉じる途中のウィンドウ）
    ///   - visibleOnly: true ならミニチュア化等で非表示のウィンドウを対象外にする
    func frontmostDocumentWindow(excluding excluded: NSWindow? = nil,
                                 visibleOnly: Bool = false) -> NSWindow? {
        for window in orderedWindows {
            if window === excluded { continue }
            if window is NSPanel { continue }
            if visibleOnly && !window.isVisible { continue }
            if window.windowController?.document is Document {
                return window
            }
        }
        return nil
    }

    /// 最前面の書類ウィンドウに対応する Document を返す。
    func frontmostDocument(excluding excluded: NSWindow? = nil,
                           visibleOnly: Bool = false) -> Document? {
        return frontmostDocumentWindow(excluding: excluded, visibleOnly: visibleOnly)?
            .windowController?.document as? Document
    }
}
