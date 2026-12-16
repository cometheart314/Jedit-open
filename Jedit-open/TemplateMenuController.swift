//
//  TemplateMenuController.swift
//  Jedit-open
//
//  File > Template メニューの構築・管理を担当
//  Application Support/<bundle-id>/Templates/ フォルダ内の書類を一覧表示し、
//  選択すると「内容を持った新規書類」(untitled) として開く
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

/// File > Template メニューの構築と管理を行うシングルトンクラス
class TemplateMenuController: NSObject, NSMenuDelegate {

    static let shared = TemplateMenuController()

    /// テンプレートフォルダの URL（Application Support/<bundle-id>/Templates/）
    var templatesFolderURL: URL {
        let bundleID = Bundle.main.bundleIdentifier ?? "jp.co.artman21.Jedit-open"
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        return appSupport.appendingPathComponent(bundleID).appendingPathComponent("Templates")
    }

    /// メニューに挿入した Template 項目（重複挿入の防止に使う）
    private weak var templateMenuItem: NSMenuItem?

    private override init() {
        super.init()
    }

    // MARK: - Menu Setup

    /// File メニューに Template サブメニューを挿入する
    /// - Returns: 作成した NSMenuItem（File メニューに挿入済み）
    @discardableResult
    func setupMenu() -> NSMenuItem? {
        // 既に挿入済みなら何もしない
        if let existing = templateMenuItem { return existing }

        guard let mainMenu = NSApp.mainMenu,
              let fileMenu = (mainMenu.item(withTitle: "File") ?? mainMenu.item(withTitle: "ファイル"))?.submenu else {
            return nil
        }

        let templateMenu = NSMenu(title: "Template".localized)
        // File メニュー本体の delegate は AppDelegate が Share 項目の差し替えに
        // 使っているため奪わない。テンプレートのサブメニューにだけ delegate を張る。
        templateMenu.delegate = self

        let menuItem = NSMenuItem(title: "Template".localized, action: nil, keyEquivalent: "")
        if let image = NSImage(systemSymbolName: "doc.on.doc", accessibilityDescription: nil) {
            menuItem.image = image
        }
        menuItem.submenu = templateMenu

        // Open Recent の直後（最初のセパレータの手前）に挿入する。
        // タイトルはローカライズで変わるため XIB の identifier で位置を決める。
        let insertIndex = fileMenuInsertIndex(in: fileMenu)
        fileMenu.insertItem(menuItem, at: insertIndex)

        templateMenuItem = menuItem
        return menuItem
    }

    /// File メニュー内で Template 項目を挿入すべき位置を求める
    private func fileMenuInsertIndex(in fileMenu: NSMenu) -> Int {
        if let index = fileMenu.items.firstIndex(where: { $0.identifier?.rawValue == "menu.file.openRecent" }) {
            return index + 1
        }
        if let index = fileMenu.items.firstIndex(where: { $0.identifier?.rawValue == "menu.file.open" }) {
            return index + 1
        }
        // identifier が取れない場合は最初のセパレータの手前
        if let index = fileMenu.items.firstIndex(where: { $0.isSeparatorItem }) {
            return index
        }
        return fileMenu.numberOfItems
    }

    // MARK: - NSMenuDelegate

    func menuNeedsUpdate(_ menu: NSMenu) {
        rebuildMenu(menu)
    }

    // MARK: - Menu Building

    /// メニューを再構築する
    private func rebuildMenu(_ menu: NSMenu) {
        menu.removeAllItems()

        let templateItems = buildTemplateItems(for: templatesFolderURL)
        if templateItems.isEmpty {
            let noTemplatesItem = NSMenuItem(title: "No Templates".localized, action: nil, keyEquivalent: "")
            noTemplatesItem.isEnabled = false
            menu.addItem(noTemplatesItem)
        } else {
            for item in templateItems {
                menu.addItem(item)
            }
        }

        menu.addItem(NSMenuItem.separator())

        let saveItem = NSMenuItem(
            title: "Save as Template…".localized,
            action: #selector(saveAsTemplate(_:)),
            keyEquivalent: ""
        )
        saveItem.target = self
        menu.addItem(saveItem)

        let openFolderItem = NSMenuItem(
            title: "Open Templates Folder".localized,
            action: #selector(openTemplatesFolder(_:)),
            keyEquivalent: ""
        )
        openFolderItem.target = self
        menu.addItem(openFolderItem)
    }

    /// 指定ディレクトリのテンプレートファイルからメニュー項目を構築（サブフォルダは再帰）
    private func buildTemplateItems(for directoryURL: URL) -> [NSMenuItem] {
        var items: [NSMenuItem] = []
        let fileManager = FileManager.default

        guard let contents = try? fileManager.contentsOfDirectory(
            at: directoryURL,
            includingPropertiesForKeys: [.isDirectoryKey, .nameKey],
            options: [.skipsHiddenFiles]
        ) else {
            return items
        }

        let sorted = contents.sorted {
            $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending
        }

        for url in sorted {
            let isDirectory = (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory ?? false
            // .rtfd などのパッケージはディレクトリだが 1 つの書類として扱う
            let isPackage = NSWorkspace.shared.isFilePackage(atPath: url.path)

            if isDirectory && !isPackage {
                let folderItem = NSMenuItem(title: url.lastPathComponent, action: nil, keyEquivalent: "")
                let submenu = NSMenu(title: url.lastPathComponent)
                let subItems = buildTemplateItems(for: url)
                if subItems.isEmpty {
                    let emptyItem = NSMenuItem(title: "No Templates".localized, action: nil, keyEquivalent: "")
                    emptyItem.isEnabled = false
                    submenu.addItem(emptyItem)
                } else {
                    for subItem in subItems {
                        submenu.addItem(subItem)
                    }
                }
                folderItem.submenu = submenu
                items.append(folderItem)
            } else {
                let menuItem = NSMenuItem(
                    title: url.deletingPathExtension().lastPathComponent,
                    action: #selector(openTemplate(_:)),
                    keyEquivalent: ""
                )
                menuItem.target = self
                menuItem.representedObject = url
                let icon = NSWorkspace.shared.icon(forFile: url.path)
                icon.size = NSSize(width: 16, height: 16)
                menuItem.image = icon
                items.append(menuItem)
            }
        }

        return items
    }

    // MARK: - Templates Folder

    /// テンプレートフォルダが無ければ作成して URL を返す
    @discardableResult
    func ensureTemplatesFolderExists() -> URL {
        let url = templatesFolderURL
        if !FileManager.default.fileExists(atPath: url.path) {
            try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        }
        return url
    }

    /// テンプレートフォルダを Finder で開く
    @objc private func openTemplatesFolder(_ sender: Any?) {
        NSWorkspace.shared.open(ensureTemplatesFolderExists())
    }

    // MARK: - Open Template

    /// テンプレートから新規書類を作成する（Option キー押下時は Finder で表示）
    @objc private func openTemplate(_ sender: NSMenuItem) {
        guard let url = sender.representedObject as? URL else { return }

        // Option キー: テンプレート本体を Finder で表示する（本体を編集したいとき用）。
        // JeditDocumentController.openDocument(withContentsOf:) は Option 押下を
        // 「Recents から削除」に割り当てているため、ここで開く経路には使えない。
        if NSEvent.modifierFlags.contains(.option) {
            NSWorkspace.shared.activateFileViewerSelecting([url])
            return
        }

        newDocument(fromTemplateAt: url)
    }

    /// テンプレートファイルの内容を持つ untitled 書類を作成して表示する
    func newDocument(fromTemplateAt url: URL) {
        // Open Panel が表示中なら閉じる
        if let docController = NSDocumentController.shared as? JeditDocumentController {
            docController.currentOpenPanel?.cancel(nil)
        }

        guard FileManager.default.fileExists(atPath: url.path) else {
            showError(title: "Could not open the template.".localized,
                      message: String(format: "“%@” could not be found.".localized, url.lastPathComponent))
            return
        }

        // 拡張子を除いた名前を新規書類の表示名にする。
        // duplicateDocument(withContentsOf:) はファイルを読み込んだうえで fileURL を
        // nil にした書類を返すため、テンプレート本体は上書きされない。
        let displayName = url.deletingPathExtension().lastPathComponent

        do {
            let duplicated = try NSDocumentController.shared.duplicateDocument(
                withContentsOf: url,
                copying: true,
                displayName: displayName
            )
            guard let document = duplicated as? Document else { return }

            // duplicateDocument は fileURL を持たない書類を返す仕様だが、ここが
            // 万一 nil でないと保存操作がテンプレート本体を上書きしてしまう。
            if document.fileURL != nil {
                document.fileURL = nil
            }

            // duplicateDocument はウィンドウ生成・表示まで行うが、失敗している場合に備える
            if document.windowControllers.isEmpty {
                document.makeWindowControllers()
                document.showWindows()
            }

            // 新規書類のウィンドウ位置をカスケードして、テンプレート由来の
            // ウィンドウ位置に重ならないようにする
            document.applyCascadeOffsetToPresetData()
            if let windowController = document.windowControllers.first as? EditorWindowController {
                windowController.applyWindowFrameFromPreset()
            }

            // テンプレートの内容は「まだどこにも保存されていない内容」なので、
            // 閉じるときに保存を問い合わせるよう編集済みとしてマークする。
            document.markProgrammaticContentAsEdited()
        } catch {
            showError(title: "Could not open the template.".localized,
                      message: error.localizedDescription)
        }
    }

    // MARK: - Save as Template

    /// 最前面の書類をテンプレートフォルダに保存する
    @objc private func saveAsTemplate(_ sender: Any?) {
        guard let document = NSApp.frontmostDocument() else {
            NSSound.beep()
            return
        }

        let defaultName = document.displayName ?? "Untitled".localized
        guard let name = askTemplateName(defaultName: defaultName) else { return }

        let folderURL = ensureTemplatesFolderExists()
        let fileExtension = templateExtension(for: document)
        var destURL = folderURL.appendingPathComponent(name)
        if destURL.pathExtension.caseInsensitiveCompare(fileExtension) != .orderedSame {
            destURL = destURL.appendingPathExtension(fileExtension)
        }

        if FileManager.default.fileExists(atPath: destURL.path) {
            guard confirmReplace(fileName: destURL.lastPathComponent) else { return }
            do {
                try FileManager.default.removeItem(at: destURL)
            } catch {
                showError(title: "Could not save the template.".localized,
                          message: error.localizedDescription)
                return
            }
        }

        // 現在のウィンドウ状態（サイズ・ツールバー・書式）を presetData に反映してから書き出す。
        // 書き出し後に拡張属性へ presetData を載せることで、テンプレートから作った書類が
        // 元書類と同じ体裁で開く。
        document.updatePresetDataFromCurrentState()

        do {
            // .saveAsOperation を渡すのは Markdown / Word 形式の書き出し分岐を通すため。
            // write() はファイルへ書くだけで document の fileURL は変更しない。
            try document.write(
                to: destURL,
                ofType: document.fileType ?? "public.rtf",
                for: .saveAsOperation,
                originalContentsURL: nil
            )
        } catch {
            showError(title: "Could not save the template.".localized,
                      message: error.localizedDescription)
            return
        }

        document.savePresetDataToExtendedAttribute(at: destURL)
        if document.documentType == .plain {
            _ = EncodingDetector.shared.writeTextEncodingToExtendedAttribute(document.documentEncoding, to: destURL)
        }
    }

    /// テンプレートに付ける拡張子を書類の形式から決める
    private func templateExtension(for document: Document) -> String {
        if document.isMarkdownDocument { return "md" }
        switch document.documentType {
        case .plain:
            if let ext = document.effectivePathExtension, !ext.isEmpty { return ext }
            return "txt"
        case .rtfd:
            return "rtfd"
        default:
            return "rtf"
        }
    }

    /// テンプレート名を入力させる。キャンセル時・空文字時は nil を返す。
    private func askTemplateName(defaultName: String) -> String? {
        let alert = NSAlert()
        alert.messageText = "Save as Template".localized
        alert.informativeText = "Enter a name for the template.".localized
        alert.addButton(withTitle: "Save".localized)
        alert.addButton(withTitle: "Cancel".localized)

        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 280, height: 24))
        field.stringValue = defaultName
        alert.accessoryView = field
        alert.window.initialFirstResponder = field

        guard alert.runModal() == .alertFirstButtonReturn else { return nil }

        // パス区切りとして解釈される文字は避ける（サブフォルダへ書き出さない）
        let sanitized = field.stringValue
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return sanitized.isEmpty ? nil : sanitized
    }

    /// 同名テンプレートの置き換え確認
    private func confirmReplace(fileName: String) -> Bool {
        let alert = NSAlert()
        alert.messageText = String(format: "“%@” already exists in the Templates folder.".localized, fileName)
        alert.informativeText = "Replacing it will overwrite the existing template.".localized
        alert.alertStyle = .warning
        alert.addButton(withTitle: "Replace Template".localized)
        alert.addButton(withTitle: "Cancel".localized)
        return alert.runModal() == .alertFirstButtonReturn
    }

    // MARK: - Error Reporting

    private func showError(title: String, message: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.alertStyle = .warning
        alert.addButton(withTitle: "OK".localized)
        alert.runModal()
    }
}

// MARK: - NSMenuItemValidation

extension TemplateMenuController: NSMenuItemValidation {

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        if menuItem.action == #selector(saveAsTemplate(_:)) {
            return NSApp.frontmostDocument() != nil
        }
        return true
    }
}
