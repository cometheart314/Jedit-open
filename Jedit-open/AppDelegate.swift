//
//  AppDelegate.swift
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

@main
class AppDelegate: NSObject, NSApplicationDelegate, NSMenuItemValidation {

    private var preferencesWindowController: PreferencesWindowController?
    private var hasHandledStartup = false
    private var isTerminating = false
    fileprivate var customShareSubmenu: NSMenu?

    func applicationWillFinishLaunching(_ notification: Notification) {
        // NSDocumentController.shared が初めてアクセスされる前にサブクラスをインスタンス化する。
        // NSDocumentController の init が自身を shared として登録する。
        _ = JeditDocumentController()

        // 表のセルの最後が入れ子の表のとき、セルの高さに入れ子の表の下の余白と罫線を含める。
        // 書類を開く (復元を含む) 前に入れる。
        NestedTableLayout.install()

        // Markdown の画像を読むために許可されたフォルダへのアクセスを開く。
        // 書類を開く (復元を含む) 前に入れる。
        LocalImageFolderAccess.shared.startAccessingSavedFolders()

        // Pro版の機能プロバイダーを登録する。
        // applicationDidFinishLaunching より前に実行する必要がある:
        //   ・前回開いていた書類の復元 (state restoration) は applicationDidFinishLaunching の
        //     完了前後で発生し、その過程で各ウィンドウの NSToolbar が再構築される
        //   ・toolbar(_:itemForItemIdentifier:) で SidebarPaneProvider の識別子を解決するため、
        //     プロバイダーが登録済みでないとツールバー項目が破棄されてしまう
        // 登録はデータ初期化のみで副作用が小さいため、will-finish フェーズに置いて安全。
        #if JEDIT_PRO
        registerProFeatures()
        #endif

        // macOS が "Help" タイトルのメニューにシステム検索フィールドを追加するのを防ぐ。
        // nib ロード直後（メニューバーの構築前）にダミーを設定する。
        NSApp.helpMenu = NSMenu(title: "DummyHelp")

        // アプリがアクティブになった時点で suppressOpenPanel を確実に解除するバックアップ
        // applicationDidFinishLaunching の 2 秒タイマーが何らかの理由で実行されなかった場合の安全策
        NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            guard self != nil else { return }
            (NSDocumentController.shared as? JeditDocumentController)?.suppressOpenPanel = false
        }
    }

    func applicationDidFinishLaunching(_ aNotification: Notification) {
        // AppleScript print コマンドの Apple Event ハンドラを登録
        // Cocoa Scripting の handlePrintScriptCommand: ルーティングが機能しないため、
        // Apple Event レベルで直接 print イベントを処理する
        NSAppleEventManager.shared().setEventHandler(
            self,
            andSelector: #selector(handlePrintAppleEvent(_:withReplyEvent:)),
            forEventClass: AEEventClass(kCoreEventClass),
            andEventID: AEEventID(kAEPrintDocuments)
        )

        // UserDefaultsのデフォルト値を登録
        UserDefaults.registerDefaults()

        // 外観設定を適用
        let appearanceOption = UserDefaults.standard.integer(forKey: UserDefaults.Keys.appearanceOption)
        AppDelegate.applyAppearance(appearanceOption)

        // File メニューのデリゲートを設定（Save As / Duplicate 切り替え用）
        setupFileMenuDelegate()

        // File > New サブメニューを構築
        setupNewDocumentSubmenu()

        // File > Template サブメニューを追加
        TemplateMenuController.shared.setupMenu()

        // Format > Font メニューに Basic Font... 項目を追加
        setupBasicFontMenuItem()

        // Format > Font メニューに Character Fore Color / Back Color サブメニューを追加
        setupCharacterColorMenus()

        // Format > Styles サブメニューを追加
        StyleMenuManager.shared.setupStylesMenu()

        // Edit > Import from iPhone or iPad メニューを設定
        setupImportFromDeviceMenuItem()

        // Script メニューを設定
        ScriptMenuController.shared.setupMenu()

        // サンプルスクリプトの初回インストール
        ScriptMenuController.shared.installSampleScriptsIfNeeded()

        // ヘルプファイルを Application Support にコピー/更新
        updateHelpFileIfNeeded()
        updateTipsFileIfNeeded()

        // Help メニューに検索フィールドを追加
        setupHelpSearchField()

        // Continuity Camera用: アプリが画像を受け取れることをServicesに登録
        let imageReturnTypes = NSImage.imageTypes.map { NSPasteboard.PasteboardType($0) }
        NSApp.registerServicesMenuSendTypes([.string, .rtf, .rtfd, .html], returnTypes: imageReturnTypes + [.tiff, .png])

        // サービスメニューの「Jedit: Open Selected Text」用にプロバイダを登録
        NSApp.servicesProvider = self

        // プリセット変更通知を監視
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(presetsDidChange(_:)),
            name: .documentPresetsDidChange,
            object: nil
        )

        // ドキュメントの開閉を監視して、開いているドキュメントのURLリストを随時保存
        // （強制終了やクラッシュ時にも復元できるようにするため）
        // また、Document Info パネルの内容を自動更新する
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(documentListDidChange(_:)),
            name: NSWindow.didBecomeMainNotification,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(documentListDidChange(_:)),
            name: NSWindow.willCloseNotification,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(documentWindowDidChange(_:)),
            name: NSWindow.didBecomeMainNotification,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(documentWindowDidChange(_:)),
            name: NSWindow.didBecomeKeyNotification,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(documentWindowWillClose(_:)),
            name: NSWindow.willCloseNotification,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(documentWindowDidChange(_:)),
            name: Document.documentTypeDidChangeNotification,
            object: nil
        )

        // 前回開いていたドキュメントを復元
        let didRestore = restoreOpenDocuments()

        // startup 処理済みフラグをセット
        hasHandledStartup = true

        // 復元ドキュメントがない場合のみ startupOption を処理する。
        // DispatchQueue.main.async で次の run loop に遅延させることで、
        // ファイルドロップによる openDocument(withContentsOf:) が先に処理される。
        // これにより、ドロップされたファイルが既に開かれている場合は startupOption をスキップできる。
        if !didRestore {
            DispatchQueue.main.async { [weak self] in
                guard let self = self else { return }
                // ファイルドロップ等で既にドキュメントが開かれていれば何もしない
                if !NSDocumentController.shared.documents.isEmpty { return }

                // ログイン時の自動起動（バックグラウンド起動）では、ウィンドウも
                // オープンパネルも開かず静かに待機する。Dock アイコンをクリックすれば
                // applicationShouldHandleReopen が startupOption に従って書類/パネルを開く。
                if self.isLikelyLoginLaunch() { return }

                let startupResult = self.handleStartupOption()
                if startupResult == .newDocument {
                    // Default プリセットで新規書類を作成
                    let menuItem = NSMenuItem()
                    menuItem.tag = 0
                    self.newDocumentWithPreset(menuItem)
                } else if startupResult == .openPanel {
                    // suppressOpenPanel を解除してから開く
                    (NSDocumentController.shared as? JeditDocumentController)?.suppressOpenPanel = false
                    NSDocumentController.shared.openDocument(nil)
                }
            }
        }

        // サポートサイトのアプリ内メッセージをチェックする
        AppMessageChecker.checkMessages()

        // 起動時の Open Panel 抑制を解除
        // macOS の State Restoration（_reopenWindowsAsNecessaryIncludingRestorableState:）が
        // 非同期の完了ハンドラ内から _doOpenUntitled → openDocument: を呼ぶため、
        // applicationDidFinishLaunching 完了後もしばらく待つ必要がある。
        // runModalOpenPanel にも抑制チェックを入れているため、二重の安全策となる。
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) {
            (NSDocumentController.shared as? JeditDocumentController)?.suppressOpenPanel = false
        }

        // Pro版の機能プロバイダーは applicationWillFinishLaunching で登録済み。
        // ここでは applicationDidFinishLaunching ライフサイクルフックを呼ぶ。
        FeatureProviderRegistry.shared.editorProvider?.applicationDidFinishLaunching()

        // View メニューの SidebarPane 表示切替項目を追加（プロバイダー登録済みの状態で実行）
        setupSidebarPaneMenuItems()
    }

    // MARK: - AppleScript Print Command

    /// AppleScript の print コマンドを Apple Event レベルで処理する。
    /// print document 1 [with properties {copies:2}] [print dialog true/false]
    @objc func handlePrintAppleEvent(_ event: NSAppleEventDescriptor, withReplyEvent reply: NSAppleEventDescriptor) {
        // direct-parameter からドキュメントを解決
        let document: Document? = {
            guard let directParam = event.paramDescriptor(forKeyword: AEKeyword(keyDirectObject)) else {
                return nil
            }
            // object specifier → NSScriptObjectSpecifier → evaluate
            if let specifier = NSScriptObjectSpecifier(descriptor: directParam),
               let doc = specifier.objectsByEvaluatingSpecifier as? Document {
                return doc
            }
            return nil
        }()

        // ドキュメントが解決できない場合は最前面ドキュメントにフォールバック
        guard let targetDocument = document ?? NSDocumentController.shared.documents.first as? Document else {
            return
        }

        // print dialog パラメータ（デフォルト: true）
        var showPrintDialog = true
        if let dialogDesc = event.paramDescriptor(forKeyword: AEKeyword(0x70646C67)) { // 'pdlg'
            showPrintDialog = dialogDesc.booleanValue
        }

        // print settings を取得
        // SDEF の record-type で定義されたキーワードコードと NSPrintInfo.AttributeKey の対応
        let keywordToAttributeKey: [AEKeyword: NSPrintInfo.AttributeKey] = [
            0x6C776370: .init(rawValue: "NSCopies"),           // 'lwcp' → copies
            0x6C77636C: .init(rawValue: "NSMustCollate"),      // 'lwcl' → collating
            0x6C776670: .init(rawValue: "NSFirstPage"),        // 'lwfp' → starting page
            0x6C776C70: .init(rawValue: "NSLastPage"),         // 'lwlp' → ending page
            0x6C776C61: .init(rawValue: "NSPagesAcross"),      // 'lwla' → pages across
            0x6C776C64: .init(rawValue: "NSPagesDown"),        // 'lwld' → pages down
            0x6C776568: .init(rawValue: "NSDetailedErrorReporting"), // 'lweh' → error handling
            0x6661786E: .init(rawValue: "NSFaxNumber"),        // 'faxn' → fax number
            0x74727072: .init(rawValue: "NSPrinterName"),      // 'trpr' → target printer
        ]
        var printSettings: [NSPrintInfo.AttributeKey: Any] = [:]
        if let settingsDesc = event.paramDescriptor(forKeyword: AEKeyword(0x70726474)) { // 'prdt'
            let count = settingsDesc.numberOfItems
            for i in 1...max(count, 1) {
                guard count > 0 else { break }
                let keyword = settingsDesc.keywordForDescriptor(at: i)
                guard keyword != 0, let valueDesc = settingsDesc.atIndex(i),
                      let attrKey = keywordToAttributeKey[keyword] else { continue }
                // 型に応じて値を変換
                if let intVal = valueDesc.coerce(toDescriptorType: typeSInt32) {
                    printSettings[attrKey] = Int(intVal.int32Value)
                } else if let boolVal = valueDesc.coerce(toDescriptorType: typeBoolean) {
                    printSettings[attrKey] = boolVal.booleanValue
                } else if let strVal = valueDesc.stringValue {
                    printSettings[attrKey] = strVal
                }
            }
        }

        // 印刷を実行
        targetDocument.print(withSettings: printSettings,
                            showPrintPanel: showPrintDialog,
                            delegate: nil,
                            didPrint: nil,
                            contextInfo: nil)
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        // 終了処理開始：ウィンドウが閉じられてもURLリストを上書きしないようにする
        isTerminating = true

        // 終了前に現在開いているドキュメントのURLを保存
        saveOpenDocumentURLs()

        return .terminateNow
    }

    func applicationWillTerminate(_ aNotification: Notification) {
        // 全ての開いているドキュメントの presetData を保存
        saveAllDocumentsPresetData()
    }

    /// 全ての開いているドキュメントの presetData を拡張属性に保存
    private func saveAllDocumentsPresetData() {
        let documentController = NSDocumentController.shared
        for document in documentController.documents {
            guard let doc = document as? Document,
                  let url = doc.fileURL,
                  doc.presetData != nil else { continue }

            // ウィンドウフレームを更新
            if let windowController = doc.windowControllers.first as? EditorWindowController,
               let window = windowController.window {
                let frame = window.frame
                doc.presetData?.view.windowX = frame.origin.x
                doc.presetData?.view.windowY = frame.origin.y
                doc.presetData?.view.windowWidth = frame.size.width
                doc.presetData?.view.windowHeight = frame.size.height
            }

            // 拡張属性に保存
            doc.savePresetDataToExtendedAttribute(at: url)
        }
    }

    /// ドキュメントの開閉時に呼ばれる（開いているドキュメントのURLリストを更新）
    @objc private func documentListDidChange(_ notification: Notification) {
        // アプリ終了処理中はスキップ（ウィンドウが順次閉じられてリストが空になるのを防ぐ）
        guard !isTerminating else { return }
        saveOpenDocumentURLs()
    }

    /// 開いているドキュメントのURLをUserDefaultsに保存
    private func saveOpenDocumentURLs() {
        let urls = NSDocumentController.shared.documents.compactMap { document -> String? in
            guard let doc = document as? Document,
                  var url = doc.fileURL else { return nil }

            // 旧形式のヘルプファイルパスを Application Support の rtfd URL に変換して保存
            if let appSupportHelpURL = self.helpFileURL {
                if url.lastPathComponent == "JeditHelp.rtf",
                   url.path != appSupportHelpURL.path {
                    url = appSupportHelpURL
                }
            }

            // セキュリティスコープ付きブックマークデータとしてURLを保存
            do {
                let bookmarkData = try url.bookmarkData(options: [.withSecurityScope], includingResourceValuesForKeys: nil, relativeTo: nil)
                return bookmarkData.base64EncodedString()
            } catch {
                // ブックマークが作れない場合はパスで保存
                return url.path
            }
        }
        UserDefaults.standard.set(urls, forKey: UserDefaults.Keys.openDocumentURLs)
    }

    /// 前回開いていたドキュメントを復元
    /// - Returns: 復元すべきドキュメントがあり、復元処理を行った場合 true
    @discardableResult
    private func restoreOpenDocuments() -> Bool {
        guard let savedURLs = UserDefaults.standard.stringArray(forKey: UserDefaults.Keys.openDocumentURLs),
              !savedURLs.isEmpty else {
            return false
        }

        // 保存されたURLリストをクリア（復元は一度だけ）
        UserDefaults.standard.removeObject(forKey: UserDefaults.Keys.openDocumentURLs)

        // システム設定「デスクトップとDock > アプリケーションを終了したときにウィンドウを閉じる」
        // がオンの場合は復元しない。当該設定はグローバルドメインの
        // NSQuitAlwaysKeepsWindows に false として書かれる。
        // 明示的に false のときだけ抑制し、未設定のときは従来通り復元する。
        if let keepsWindows = UserDefaults.standard.object(forKey: "NSQuitAlwaysKeepsWindows") as? Bool,
           keepsWindows == false {
            return false
        }

        // Shiftキーが押されている場合は復元をスキップ（壊れたファイルによるフリーズ対策）
        if NSEvent.modifierFlags.contains(.shift) {
            return false
        }

        // 旧形式ヘルプパスの変換用
        let oldBundleHelpPath = Bundle.main.bundleURL.appendingPathComponent("Contents/Resources/JeditHelp.rtf").path
        let oldAppSupportHelpPath: String? = {
            guard let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else { return nil }
            return appSupport.appendingPathComponent("Jedit/Help/JeditHelp.rtf").path
        }()

        for savedURL in savedURLs {
            // まずブックマークとして復元を試みる
            if let bookmarkData = Data(base64Encoded: savedURL) {
                var isStale = false
                if var url = try? URL(resolvingBookmarkData: bookmarkData, options: [.withSecurityScope], relativeTo: nil, bookmarkDataIsStale: &isStale) {
                    _ = url.startAccessingSecurityScopedResource()
                    // 旧形式ヘルプ URL を Application Support に変換
                    if let appSupportURL = self.helpFileURL {
                        if url.path == oldBundleHelpPath {
                            url = appSupportURL
                        } else if let oldPath = oldAppSupportHelpPath, url.path == oldPath {
                            url = appSupportURL
                        }
                    }
                    NSDocumentController.shared.openDocument(withContentsOf: url, display: true) { _, _, _ in }
                    continue
                }
            }

            // ブックマーク復元に失敗した場合はパスとして扱う
            var url = URL(fileURLWithPath: savedURL)
            // 旧形式ヘルプパスを Application Support の rtfd に変換
            if let appSupportURL = self.helpFileURL {
                if savedURL == oldBundleHelpPath {
                    url = appSupportURL
                } else if let oldPath = oldAppSupportHelpPath, savedURL == oldPath {
                    url = appSupportURL
                }
            }
            if FileManager.default.fileExists(atPath: url.path) {
                NSDocumentController.shared.openDocument(withContentsOf: url, display: true) { _, _, _ in }
            }
        }
        return true
    }

    func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool {
        return true
    }

    // MARK: - Application Open Handling

    func applicationShouldOpenUntitledFile(_ sender: NSApplication) -> Bool {
        // 起動時は常に false を返す。
        // startupOption の処理は applicationDidFinishLaunching で
        // restoreOpenDocuments() の後に行う。
        // これにより、ドキュメント復元前にダイアログが表示される問題を防ぐ。
        if !hasHandledStartup {
            return false
        }
        // 起動後は applicationShouldHandleReopen で処理するため false を返す
        return false
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        // 既にウィンドウが表示されている場合は何もしない
        if flag {
            return false
        }

        // ウィンドウがない場合、startupOption に従って処理
        let action = handleStartupOption()
        switch action {
        case .newDocument:
            // Default プリセットで新規書類を作成
            let menuItem = NSMenuItem()
            menuItem.tag = 0
            newDocumentWithPreset(menuItem)
            return false
        case .openPanel:
            NSDocumentController.shared.openDocument(nil)
            return false
        case .doNothing:
            return false
        }
    }

    /// startupOption の処理結果
    private enum StartupAction {
        case doNothing
        case newDocument
        case openPanel
    }

    /// startupOption に応じた処理を決定
    /// - Returns: 実行すべきアクション
    private func handleStartupOption() -> StartupAction {
        let startupOption = UserDefaults.standard.integer(forKey: UserDefaults.Keys.startupOption)
        switch startupOption {
        case 0: // Do Nothing
            return .doNothing
        case 1: // Open New Document
            return .newDocument
        case 2: // Show Open Panel
            return .openPanel
        default:
            return .doNothing
        }
    }

    /// ログイン時の自動起動による起動かどうかを推定する。
    /// 自動起動（ログイン項目）が有効、かつアプリがバックグラウンドで起動された
    /// （= 最前面でない）場合に true を返す。macOS はログイン項目を非アクティブ
    /// 状態で起動するため、これを手掛かりにユーザーによる手動起動と区別する。
    /// 自動起動を有効にしていないユーザーでは常に false となり、通常起動を誤って
    /// 抑制することはない。
    private func isLikelyLoginLaunch() -> Bool {
        guard UserDefaults.standard.bool(forKey: UserDefaults.Keys.autoStartOption) else {
            return false
        }
        return !NSApp.isActive
    }

    // MARK: - Dock Menu

    func applicationDockMenu(_ sender: NSApplication) -> NSMenu? {
        let menu = NSMenu()

        // New サブメニュー
        let newItem = NSMenuItem(title: "New".localized, action: nil, keyEquivalent: "")
        let newSubmenu = NSMenu()
        let presets = DocumentPresetManager.shared.presets
        for (index, preset) in presets.enumerated() {
            let item = NSMenuItem(title: preset.displayName, action: #selector(dockMenuNewWithPreset(_:)), keyEquivalent: "")
            item.tag = index
            item.target = self
            newSubmenu.addItem(item)
        }
        newSubmenu.addItem(NSMenuItem.separator())
        let clipboardItem = NSMenuItem(title: "Clipboard".localized, action: #selector(newDocumentFromClipboard(_:)), keyEquivalent: "")
        clipboardItem.target = self
        newSubmenu.addItem(clipboardItem)
        newItem.submenu = newSubmenu
        menu.addItem(newItem)

        return menu
    }

    @objc private func dockMenuNewWithPreset(_ sender: NSMenuItem) {
        newDocumentWithPreset(sender)
    }

    // MARK: - Document Info Panel

    @IBAction func showDocumentInfo(_ sender: Any?) {
        DocumentInfoPanelController.shared.showPanel()
    }

    // MARK: - Bookmark Panel

    @IBAction func showBookmarkPanel(_ sender: Any?) {
        BookmarkPanelController.shared.showPanel()
    }

    // MARK: - Style Info Panel

    @IBAction func showStyleInfoPanel(_ sender: Any?) {
        StyleInfoPanelController.shared.showPanel()
    }

    /// ドキュメントウィンドウがメイン/キーになった時にDocument Info パネルを更新
    @objc private func documentWindowDidChange(_ notification: Notification) {
        // 通知元ウィンドウからドキュメントを直接取得して更新
        if let window = notification.object as? NSWindow,
           !(window is NSPanel),
           let windowController = window.windowController,
           let document = windowController.document as? Document {
            DocumentInfoPanelController.shared.updateForDocument(document)
        } else {
            // documentTypeDidChangeNotification など、ウィンドウ以外からの通知
            DocumentInfoPanelController.shared.updateForCurrentDocument()
        }
    }

    /// ドキュメントウィンドウが閉じられる時にDocument Info パネルを更新
    /// ウィンドウが閉じた後に次のドキュメントを反映するため少し遅延させる
    /// 全てのドキュメントウィンドウが閉じられた場合はパネルも閉じる
    @objc private func documentWindowWillClose(_ notification: Notification) {
        DispatchQueue.main.async {
            // 残りのドキュメントウィンドウがあるか確認
            let hasDocumentWindow = NSApp.frontmostDocumentWindow(
                excluding: notification.object as? NSWindow) != nil

            if hasDocumentWindow {
                DocumentInfoPanelController.shared.updateForCurrentDocument()
            } else {
                // 全てのドキュメントウィンドウが閉じられた
                DocumentInfoPanelController.shared.closePanel()
            }
        }
    }

    // MARK: - Preferences

    @IBAction func showPreferences(_ sender: Any?) {
        if preferencesWindowController == nil {
            preferencesWindowController = PreferencesWindowController()
        }
        preferencesWindowController?.showWindow(sender)
        preferencesWindowController?.window?.makeKeyAndOrderFront(sender)
    }

    /// Preferencesウィンドウを表示し、指定されたカテゴリを選択
    func showPreferencesWindow(selectingCategory identifier: String) {
        if preferencesWindowController == nil {
            preferencesWindowController = PreferencesWindowController()
        }
        preferencesWindowController?.showWindow(nil)
        preferencesWindowController?.window?.makeKeyAndOrderFront(nil)
        preferencesWindowController?.selectCategory(identifier: identifier)
    }

    /// Styles設定画面を開く（メニューから呼び出し用）
    @objc func showStylesPreferences(_ sender: Any?) {
        showPreferencesWindow(selectingCategory: "styles")
    }

    // MARK: - Appearance

    /// 外観設定を適用
    static func applyAppearance(_ option: Int) {
        switch option {
        case 0: // System
            NSApp.appearance = nil
        case 1: // Light
            NSApp.appearance = NSAppearance(named: .aqua)
        case 2: // Dark
            NSApp.appearance = NSAppearance(named: .darkAqua)
        default:
            NSApp.appearance = nil
        }
    }

    // MARK: - Basic Font Menu Item

    /// Format > Font メニューに Basic Font... 項目を追加
    private func setupBasicFontMenuItem() {
        guard let mainMenu = NSApp.mainMenu,
              let formatMenu = (mainMenu.item(withTitle: "Format") ?? mainMenu.item(withTitle: "フォーマット"))?.submenu,
              let fontMenuItem = formatMenu.item(withTitle: "Font") ?? formatMenu.item(withTitle: "フォント"),
              let fontSubmenu = fontMenuItem.submenu else {
            return
        }

        // セパレータを追加
        fontSubmenu.addItem(NSMenuItem.separator())

        // Basic Font... メニュー項目を追加
        let basicFontItem = NSMenuItem(
            title: "Basic Font...".localized,
            action: #selector(EditorWindowController.showBasicFont(_:)),
            keyEquivalent: ""
        )
        fontSubmenu.addItem(basicFontItem)
    }

    // MARK: - Sidebar Pane Menu Items

    /// View メニューに、登録された SidebarPaneProvider ごとの表示切替項目を追加する。
    /// 表示位置: "Show Inspector Bar" の直後（区切り線を挟む）。
    private func setupSidebarPaneMenuItems() {
        let providers = FeatureProviderRegistry.shared.sidebarPaneProviders
        guard !providers.isEmpty,
              let mainMenu = NSApp.mainMenu,
              let viewMenu = (mainMenu.item(withTitle: "View") ?? mainMenu.item(withTitle: "表示"))?.submenu else {
            return
        }

        // "Show Inspector Bar" のインデックスを探す（見つからなければ末尾）
        var insertIndex = viewMenu.numberOfItems
        for i in 0..<viewMenu.numberOfItems {
            let title = viewMenu.items[i].title
            if title == "Show Inspector Bar" || title == "Hide Inspector Bar"
                || title == "インスペクタバーを表示" || title == "インスペクタバーを隠す" {
                insertIndex = i + 1
                break
            }
        }

        // 区切り線
        let separator = NSMenuItem.separator()
        viewMenu.insertItem(separator, at: insertIndex)
        insertIndex += 1

        for provider in providers {
            // 初期 title は "Show <displayName>"（書類が無い時の静的表示用）。
            // 開いている書類がある時は EditorWindowController.validateMenuItem で
            // 表示状態に応じて "Show <displayName>" / "Hide <displayName>" に切替わる。
            let title = String(format: "Show %@".localized, provider.displayName)
            let item = NSMenuItem(
                title: title,
                action: #selector(EditorWindowController.toggleSidebarPane(_:)),
                keyEquivalent: ""
            )
            item.representedObject = provider.identifier
            // target を nil にしてレスポンダチェーン経由で EditorWindowController に届ける
            item.target = nil
            viewMenu.insertItem(item, at: insertIndex)
            insertIndex += 1
        }
    }

    // MARK: - Import from iPhone or iPad

    /// Edit > Import from iPhone or iPad メニュー項目をコードから追加
    private func setupImportFromDeviceMenuItem() {
        guard let mainMenu = NSApp.mainMenu,
              let editMenu = (mainMenu.item(withTitle: "Edit") ?? mainMenu.item(withTitle: "編集"))?.submenu else {
            return
        }

        // Insertサブメニューの後（セパレータの前）に挿入
        // セパレータ "attach-files-sep" の位置を探す
        var insertIndex = editMenu.numberOfItems
        for i in 0..<editMenu.numberOfItems {
            let item = editMenu.items[i]
            if item.isSeparatorItem,
               i > 0,
               (editMenu.items[i - 1].title == "Insert" || editMenu.items[i - 1].title == "挿入") {
                insertIndex = i
                break
            }
        }

        // Import from iPhone or iPad メニュー項目を作成
        // standardImportFromDeviceMenuItem を使用（SidecarSubmenuを含む標準メニュー項目を取得）
        let sel = NSSelectorFromString("standardImportFromDeviceMenuItem")
        if NSMenuItem.responds(to: sel),
           let result = NSMenuItem.perform(sel),
           let importItem = result.takeUnretainedValue() as? NSMenuItem {
            editMenu.insertItem(importItem, at: insertIndex)
        } else {
            // フォールバック: 手動で作成
            let importItem = NSMenuItem(title: "Import from iPhone or iPad", action: nil, keyEquivalent: "")
            importItem.identifier = NSMenuItem.importFromDeviceIdentifier
            importItem.submenu = NSMenu()
            editMenu.insertItem(importItem, at: insertIndex)
        }
    }

    // MARK: - Character Color Menus

    /// Format > Font メニューに Character Fore Color / Back Color サブメニューを追加
    private func setupCharacterColorMenus() {
        guard let mainMenu = NSApp.mainMenu,
              let formatMenu = (mainMenu.item(withTitle: "Format") ?? mainMenu.item(withTitle: "フォーマット"))?.submenu,
              let fontMenuItem = formatMenu.item(withTitle: "Font") ?? formatMenu.item(withTitle: "フォント"),
              let fontSubmenu = fontMenuItem.submenu else {
            return
        }

        // セパレータを追加
        fontSubmenu.addItem(NSMenuItem.separator())

        // Character Fore Color サブメニューを追加
        let foreColorItem = NSMenuItem(
            title: "Character Fore Color".localized,
            action: nil,
            keyEquivalent: ""
        )
        let foreColorSubmenu = NSMenu(title: "Character Fore Color")
        setupCharForeColorMenu(foreColorSubmenu)
        foreColorItem.submenu = foreColorSubmenu
        fontSubmenu.addItem(foreColorItem)

        // Character Back Color サブメニューを追加
        let backColorItem = NSMenuItem(
            title: "Character Back Color".localized,
            action: nil,
            keyEquivalent: ""
        )
        let backColorSubmenu = NSMenu(title: "Character Back Color")
        setupCharBackColorMenu(backColorSubmenu)
        backColorItem.submenu = backColorSubmenu
        fontSubmenu.addItem(backColorItem)
    }

    /// Character Fore Color サブメニューを構築
    private func setupCharForeColorMenu(_ menu: NSMenu) {
        let colorEntries: [(String, NSColor)] = [
            ("Text Color",  .textColor),
            ("Red",         .systemRed),
            ("Orange",      .systemOrange),
            ("Yellow",      .systemYellow),
            ("Green",       .systemGreen),
            ("Mint",        .systemMint),
            ("Teal",        .systemTeal),
            ("Cyan",        .systemCyan),
            ("Blue",        .systemBlue),
            ("Indigo",      .systemIndigo),
            ("Purple",      .systemPurple),
            ("Pink",        .systemPink),
            ("Brown",       .systemBrown),
            ("Gray",        .systemGray),
        ]

        for (index, (name, color)) in colorEntries.enumerated() {
            let item = NSMenuItem(
                title: "",
                action: #selector(JeditTextView.changeForeColor(_:)),
                keyEquivalent: ""
            )
            item.tag = index
            item.representedObject = color
            item.image = createColorSwatchImage(color: color)

            // attributedTitle でシステムカラーを使ってタイトルを表示
            let localizedName = name.localized
            let attrTitle = NSAttributedString(
                string: localizedName,
                attributes: [.foregroundColor: color]
            )
            item.attributedTitle = attrTitle
            menu.addItem(item)
        }

        menu.addItem(NSMenuItem.separator())

        let otherItem = NSMenuItem(
            title: "Other Color...".localized,
            action: #selector(JeditTextView.orderFrontForeColorPanel(_:)),
            keyEquivalent: ""
        )
        menu.addItem(otherItem)
    }

    /// Character Back Color サブメニューを構築
    private func setupCharBackColorMenu(_ menu: NSMenu) {
        let colorNames = ["Clear", "Salmon", "Carnation", "Lavender", "Ice", "Flora", "Banana"]

        let colors: [(CGFloat, CGFloat, CGFloat)] = [
            (1, 1, 1),                      // Clear (White)
            (1, 0.75, 0.75),                // Salmon
            (1, 0.75, 1),                   // Carnation
            (0.75, 0.75, 1),                // Lavender
            (0.75, 1, 1),                   // Ice
            (0.75, 1, 0.75),                // Flora
            (1, 1, 0.75)                    // Banana
        ]

        for (index, name) in colorNames.enumerated() {
            let item = NSMenuItem(
                title: name.localized,
                action: #selector(JeditTextView.changeBackColor(_:)),
                keyEquivalent: ""
            )
            item.tag = index
            let (r, g, b) = colors[index]
            let color = NSColor(calibratedRed: r, green: g, blue: b, alpha: 1.0)
            // Clear の場合は nil を設定（背景色なし）
            item.representedObject = (name == "Clear") ? nil : color
            item.image = createColorSwatchImage(color: color)
            menu.addItem(item)

            // Clear の後にセパレータを追加
            if name == "Clear" {
                menu.addItem(NSMenuItem.separator())
            }
        }

        menu.addItem(NSMenuItem.separator())

        let otherItem = NSMenuItem(
            title: "Other Color...".localized,
            action: #selector(JeditTextView.orderFrontBackColorPanel(_:)),
            keyEquivalent: ""
        )
        menu.addItem(otherItem)
    }

    /// カラースウォッチ画像を作成（ダイナミックカラー対応）
    private func createColorSwatchImage(color: NSColor) -> NSImage {
        let size = NSSize(width: 20, height: 12)
        let image = NSImage(size: size, flipped: false) { rect in
            color.setFill()
            NSBezierPath.fill(rect)
            NSColor.separatorColor.setStroke()
            NSBezierPath.stroke(rect)
            return true
        }
        image.isTemplate = false
        return image
    }

    // MARK: - File Menu (Save As / Duplicate 切り替え)

    /// File メニューのデリゲートを設定する。
    /// macOS が File メニューに自動追加する Share サブメニューは、未保存書類を
    /// テキストデータとして渡してしまい、メモ帳等で RTF ソースのまま貼られる。
    /// menuWillOpen で自前の Share 項目に差し替えて、適切な拡張子を持つ
    /// 一時ファイルを書き出してから NSSharingServicePicker を出す方式にする。
    private func setupFileMenuDelegate() {
        guard let mainMenu = NSApp.mainMenu,
              let fileMenu = (mainMenu.item(withTitle: "File") ?? mainMenu.item(withTitle: "ファイル"))?.submenu else {
            return
        }
        fileMenu.delegate = self
    }

    // MARK: - New Document Submenu

    /// File > New サブメニューを構築（カスタムプリセットを追加）
    private func setupNewDocumentSubmenu() {
        rebuildNewDocumentSubmenu()
    }

    /// プリセット変更通知を受信した時の処理
    @objc private func presetsDidChange(_ notification: Notification) {
        rebuildNewDocumentSubmenu()
    }

    /// File > 新規ウィンドウ / 新規タブ サブメニューを再構築（カスタムプリセットを動的に追加）
    func rebuildNewDocumentSubmenu() {
        guard let mainMenu = NSApp.mainMenu,
              let fileMenu = (mainMenu.item(withTitle: "File") ?? mainMenu.item(withTitle: "ファイル"))?.submenu else {
            return
        }
        // ローカライズでタイトルが変わるため、識別子で探す
        func submenu(withIdentifier id: String) -> NSMenu? {
            fileMenu.items.first { $0.identifier?.rawValue == id }?.submenu
        }
        if let windowSubmenu = submenu(withIdentifier: "menu.file.new") {
            rebuildPresetSubmenu(windowSubmenu,
                                 presetAction: #selector(newDocumentWithPreset(_:)),
                                 clipboardAction: #selector(newDocumentFromClipboard(_:)))
        }
        if let tabSubmenu = submenu(withIdentifier: "menu.file.newTab") {
            rebuildPresetSubmenu(tabSubmenu,
                                 presetAction: #selector(newTabWithPreset(_:)),
                                 clipboardAction: #selector(newTabFromClipboard(_:)))
        }
    }

    /// プリセット一覧のサブメニューを再構築する。
    /// ビルトイン項目（tag 0, 1, 2）は XIB 定義をそのまま使い（ショートカット設定を
    /// 保つため作り直さない）、名前だけ更新する。カスタムプリセットとクリップボード項目は作り直す。
    private func rebuildPresetSubmenu(_ newSubmenu: NSMenu, presetAction: Selector, clipboardAction: Selector) {
        // DocumentPresetManagerからプリセットを取得
        let presets = DocumentPresetManager.shared.presets

        // ビルトイン項目（tag 0, 1, 2）の名前を更新
        let builtInCount = 3
        for index in 0..<builtInCount {
            if index < presets.count,
               let menuItem = newSubmenu.item(withTag: index) {
                menuItem.title = presets[index].displayName
            }
        }

        // カスタムプリセット（index 3以降）を削除して再追加
        while newSubmenu.items.count > builtInCount {
            newSubmenu.removeItem(at: builtInCount)
        }

        // カスタムプリセット（index 3以降）を追加
        for index in builtInCount..<presets.count {
            let preset = presets[index]
            let menuItem = NSMenuItem(
                title: preset.displayName,
                action: presetAction,
                keyEquivalent: ""
            )
            menuItem.tag = index
            menuItem.target = self
            newSubmenu.addItem(menuItem)
        }

        // セパレータとClipboard項目を追加
        newSubmenu.addItem(NSMenuItem.separator())
        let clipboardItem = NSMenuItem(
            title: "Clipboard".localized,
            action: clipboardAction,
            keyEquivalent: ""
        )
        clipboardItem.target = self
        newSubmenu.addItem(clipboardItem)
    }

    // MARK: - New Tab

    /// true の間に作成される新規書類は、ウィンドウではなく前面ウィンドウのタブとして開く。
    private var opensNewDocumentInTab = false

    /// プリセットを使用して新規書類をタブで作成
    @IBAction func newTabWithPreset(_ sender: NSMenuItem) {
        opensNewDocumentInTab = true
        defer { opensNewDocumentInTab = false }
        newDocumentWithPreset(sender)
    }

    /// クリップボードの内容から新規書類をタブで作成
    @IBAction func newTabFromClipboard(_ sender: Any?) {
        opensNewDocumentInTab = true
        defer { opensNewDocumentInTab = false }
        newDocumentFromClipboard(sender)
    }

    /// 新規タブの合流先となるウィンドウ（前面のエディタウィンドウ）
    func tabHostWindow() -> NSWindow? {
        func isHost(_ window: NSWindow?) -> Bool {
            guard let window = window else { return false }
            return window.isVisible
                && window.tabbingMode != .disallowed
                && window.windowController is EditorWindowController
        }
        if isHost(NSApp.mainWindow) { return NSApp.mainWindow }
        // メインウィンドウがパネル等の場合は、前面から順に最初のエディタウィンドウ
        return NSApp.orderedWindows.first { isHost($0) }
    }

    /// ウィンドウコントローラ未作成の書類を表示する。inTab が true なら前面の
    /// エディタウィンドウのタブとして合流させ、合流先が無ければ通常のウィンドウで開く。
    /// タブ合流後も showWindows() を呼ぶ（Markdown の再パース等の表示後処理を通すため。
    /// タブグループ合流済みなのでプリセットのフレームは適用されない）。
    func showDocument(_ document: NSDocument, inTab: Bool) {
        if document.windowControllers.isEmpty {
            document.makeWindowControllers()
        }
        if inTab,
           let host = tabHostWindow(),
           let newWindow = document.windowControllers.first?.window,
           newWindow !== host,
           newWindow.tabbedWindows?.contains(host) != true {
            host.addTabbedWindow(newWindow, ordered: .above)
        }
        document.showWindows()
    }

    /// 新規書類のウィンドウを表示する。新規タブ指定時は前面ウィンドウのタブとして開く。
    private func presentNewDocument(_ document: Document) {
        showDocument(document, inTab: opensNewDocumentInTab)
    }

    /// プリセットを使用して新規書類を作成
    @IBAction func newDocumentWithPreset(_ sender: NSMenuItem) {
        // Open Panel が表示中なら閉じる
        if let docController = NSDocumentController.shared as? JeditDocumentController {
            docController.currentOpenPanel?.cancel(nil)
        }

        let presetIndex = sender.tag
        guard let preset = DocumentPresetManager.shared.preset(at: presetIndex) else {
            // プリセットが見つからない場合はデフォルトの新規書類を作成
            NSDocumentController.shared.newDocument(sender)
            return
        }

        // 新規ドキュメントを作成
        do {
            let document = try NSDocumentController.shared.makeUntitledDocument(ofType: "public.plain-text") as? Document
            if let document = document {
                // プリセットデータを適用
                document.applyPresetData(preset.data)
                document.newDocumentPresetUTI = preset.uti

                // 新規書類のウィンドウ位置をカスケード
                document.applyCascadeOffsetToPresetData()

                // ドキュメントをDocumentControllerに追加
                NSDocumentController.shared.addDocument(document)

                // ウィンドウを表示
                presentNewDocument(document)

                // showWindows()の後にウィンドウフレームを再設定
                // （showWindows()がウィンドウ位置を変更することがあるため）
                if let windowController = document.windowControllers.first as? EditorWindowController {
                    windowController.applyWindowFrameFromPreset()
                }
            }
        } catch {
            print("Error creating document: \(error)")
            // エラー時はデフォルトの新規書類を作成
            NSDocumentController.shared.newDocument(sender)
        }
    }

    // MARK: - New Document from Clipboard

    /// クリップボードにテキストや画像がペースト可能かどうかを判定
    private func clipboardHasPasteableContent() -> Bool {
        let pasteboard = NSPasteboard.general
        let types: [NSPasteboard.PasteboardType] = [.rtfd, .rtf, .tiff, .png, .string]
        return pasteboard.availableType(from: types) != nil
    }

    /// クリップボードの内容から新規書類を作成
    @IBAction func newDocumentFromClipboard(_ sender: Any?) {
        // Open Panel が表示中なら閉じる
        if let docController = NSDocumentController.shared as? JeditDocumentController {
            docController.currentOpenPanel?.cancel(nil)
        }

        let pasteboard = NSPasteboard.general

        // RTFD（画像含むリッチテキスト）を優先チェック
        if let rtfdData = pasteboard.data(forType: .rtfd),
           let attributedString = NSAttributedString(rtfd: RTFPercentWidth.corrected(flatRTFD: rtfdData), documentAttributes: nil) {
            createRichTextDocument(with: attributedString, isRTFD: true)
            return
        }

        // RTF をチェック
        if let rtfData = pasteboard.data(forType: .rtf),
           let attributedString = NSAttributedString(rtf: RTFPercentWidth.corrected(rtf: rtfData), documentAttributes: nil) {
            createRichTextDocument(with: attributedString)
            return
        }

        // 画像データ（TIFF/PNG）をチェック
        if let imageData = pasteboard.data(forType: .tiff) ?? pasteboard.data(forType: .png),
           let image = NSImage(data: imageData) {
            let attachment = NSTextAttachment()
            let cell = ResizableImageAttachmentCell(image: image, displaySize: image.size)
            attachment.attachmentCell = cell
            let attributedString = NSAttributedString(attachment: attachment)
            createRichTextDocument(with: attributedString, isRTFD: true)
            return
        }

        // プレーンテキストをチェック
        if let string = pasteboard.string(forType: .string) {
            createPlainTextDocument(with: string)
            return
        }
    }

    /// Rich Text（RTF/RTFD）の新規書類を作成してAttributedStringを設定
    /// - Parameters:
    ///   - attributedString: 設定するAttributedString
    ///   - isRTFD: true の場合 RTFD（添付ファイルを含む）として作成
    private func createRichTextDocument(with attributedString: NSAttributedString, isRTFD: Bool = false) {
        do {
            // NSDocument の fileType を最初から正しい UTI で作る。
            // "public.plain-text" で作ると fileType が plain text のままになり、
            // autosave のファイル名や保存ダイアログの拡張子候補が .txt に
            // なってしまう (内容はリッチテキストなのに .txt が提案される)。
            let typeName = isRTFD ? "com.apple.rtfd" : "public.rtf"
            guard let document = try NSDocumentController.shared.makeUntitledDocument(ofType: typeName) as? Document else { return }

            document.applyPresetData(NewDocData.richText)
            // RTFD の場合はドキュメントタイプを rtfd に変更（添付ファイルを保持するため）
            if isRTFD {
                document.documentType = .rtfd
            }

            // 新規書類のウィンドウ位置をカスケード
            document.applyCascadeOffsetToPresetData()

            NSDocumentController.shared.addDocument(document)
            presentNewDocument(document)

            // ウィンドウ表示後にコンテンツを設定。
            // 他アプリ (例: ライトモードの Safari) から取得したテキストは黒固定の
            // 文字色を持つことが多く、そのまま入れるとダークモードの書類で見えなく
            // なる。ペーストと同じ色正規化を適用してから設定する (黒→動的 textColor 等)。
            // ライブなテキストビューに依存しないよう、対象ウインドウの実効アピア
            // ランスで判定する static 正規化を使う。
            let windowController = document.windowControllers.first as? EditorWindowController
            let isDark = (windowController?.window?.effectiveAppearance
                          ?? NSApp.effectiveAppearance)
                .bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            let normalized = JeditTextView.normalizedColorsForAppearance(attributedString, isDark: isDark)
            document.textStorage.setAttributedString(normalized)

            // プログラムで内容を流し込んだだけでは変更カウントが立たず、しかも初期
            // ロード完了クリアに打ち消されて、未保存のまま保存確認なしで閉じられて
            // しまう。保留中のクリアを取り消したうえで編集済みとしてマークする。
            document.markProgrammaticContentAsEdited()

            windowController?.applyWindowFrameFromPreset()
        } catch {
            print("Error creating rich text document from clipboard: \(error)")
        }
    }

    /// Plain Text の新規書類を作成してテキストを設定
    private func createPlainTextDocument(with text: String) {
        do {
            guard let document = try NSDocumentController.shared.makeUntitledDocument(ofType: "public.plain-text") as? Document else { return }

            document.applyPresetData(NewDocData.plainText)

            // 新規書類のウィンドウ位置をカスケード
            document.applyCascadeOffsetToPresetData()

            NSDocumentController.shared.addDocument(document)
            presentNewDocument(document)

            // ウィンドウ表示後にコンテンツを設定。
            // 生の String を replaceCharacters で入れると色・フォント属性が付かず、
            // 既定の純黒文字になってダークモードで見えなくなる。タイプ時と同じ
            // typingAttributes（動的テキストカラーとフォントを含む）を付与して
            // 差し込み、通常入力と同じ見た目にする。
            let windowController = document.windowControllers.first as? EditorWindowController
            var attrs = (windowController?.currentTextView())?.typingAttributes ?? [:]
            if attrs[.foregroundColor] == nil {
                attrs[.foregroundColor] = NSColor.textColor
            }
            let fullRange = NSRange(location: 0, length: document.textStorage.length)
            document.textStorage.replaceCharacters(
                in: fullRange,
                with: NSAttributedString(string: text, attributes: attrs))

            // プログラムで内容を流し込んだだけでは変更カウントが立たず、しかも初期
            // ロード完了クリアに打ち消されて、未保存のまま保存確認なしで閉じられて
            // しまう。保留中のクリアを取り消したうえで編集済みとしてマークする。
            document.markProgrammaticContentAsEdited()

            windowController?.applyWindowFrameFromPreset()
        } catch {
            print("Error creating plain text document from clipboard: \(error)")
        }
    }

    // MARK: - Services Menu

    /// サービスメニュー「Jedit: Open Selected Text」のハンドラ
    /// 他のアプリケーションの選択テキストを新規書類で開く
    @objc func openSelection(_ pasteboard: NSPasteboard, userData: String, error: AutoreleasingUnsafeMutablePointer<NSString?>) {
        // RTFD（画像含むリッチテキスト）を優先チェック
        if let rtfdData = pasteboard.data(forType: .rtfd),
           let attributedString = NSAttributedString(rtfd: RTFPercentWidth.corrected(flatRTFD: rtfdData), documentAttributes: nil) {
            createRichTextDocument(with: attributedString, isRTFD: true)
            return
        }

        // RTF をチェック
        if let rtfData = pasteboard.data(forType: .rtf),
           let attributedString = NSAttributedString(rtf: RTFPercentWidth.corrected(rtf: rtfData), documentAttributes: nil) {
            createRichTextDocument(with: attributedString)
            return
        }

        // HTML をチェック（ブラウザ等は RTF ではなく HTML でリッチテキストを渡す）。
        // 取り込めればリッチ書類として開く（色正規化は createRichTextDocument 内で適用）。
        for htmlType in [NSPasteboard.PasteboardType.html,
                         NSPasteboard.PasteboardType("Apple HTML pasteboard type")] {
            if let htmlData = pasteboard.data(forType: htmlType),
               let attributedString = try? NSAttributedString(
                    data: htmlData,
                    options: [.documentType: NSAttributedString.DocumentType.html,
                              .characterEncoding: String.Encoding.utf8.rawValue],
                    documentAttributes: nil) {
                createRichTextDocument(with: attributedString)
                return
            }
        }

        // プレーンテキストをチェック
        if let string = pasteboard.string(forType: .string) {
            createPlainTextDocument(with: string)
            return
        }

        error.pointee = "No suitable text data found on the pasteboard." as NSString
    }

    /// サービスメニュー「Open with Jedit」のハンドラ
    /// Finder などで選択されたファイルパスを受け取りファイルを開く
    @objc func openFile(_ pasteboard: NSPasteboard, userData: String, error: AutoreleasingUnsafeMutablePointer<NSString?>) {
        // URL として取得を試みる
        if let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL], !urls.isEmpty {
            let docController = NSDocumentController.shared
            for url in urls {
                docController.openDocument(withContentsOf: url, display: true) { _, _, _ in }
            }
            return
        }

        // テキスト（ファイルパス）として取得を試みる
        if let path = pasteboard.string(forType: .string), !path.isEmpty {
            let url = URL(fileURLWithPath: path)
            if FileManager.default.fileExists(atPath: url.path) {
                NSDocumentController.shared.openDocument(withContentsOf: url, display: true) { _, _, _ in }
                return
            }
        }

        error.pointee = "No file path found on the pasteboard." as NSString
    }

    // MARK: - Help

    /// Application Support 内のヘルプファイルの URL を返す
    private var helpFileURL: URL? {
        guard let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else {
            return nil
        }
        return appSupport.appendingPathComponent("Jedit/Help/JeditHelp.rtfd")
    }

    /// Application Support 内の Tips ファイルの URL を返す
    private var tipsFileURL: URL? {
        guard let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else {
            return nil
        }
        return appSupport.appendingPathComponent("Jedit/Help/JeditTips.rtf")
    }

    /// バンドル内の JeditHelp.rtfd.zip を Application Support にコピー・展開する
    /// バンドル内の zip の方が新しい場合、または Application Support にまだない場合に実行する。
    /// zip から展開することで、拡張属性（xattr）を含むオリジナルの状態を再現する。
    private func updateHelpFileIfNeeded() {
        guard let bundleZipURL = Bundle.main.url(forResource: "JeditHelp.rtfd", withExtension: "zip"),
              let destRtfdURL = helpFileURL else { return }

        let fm = FileManager.default
        let destDir = destRtfdURL.deletingLastPathComponent()
        let destZipURL = destDir.appendingPathComponent("JeditHelp.rtfd.zip")

        // ディレクトリを作成
        try? fm.createDirectory(at: destDir, withIntermediateDirectories: true)

        // 旧形式の .rtf ファイルが残っていれば削除
        let oldRTFURL = destDir.appendingPathComponent("JeditHelp.rtf")
        if fm.fileExists(atPath: oldRTFURL.path) {
            try? fm.removeItem(at: oldRTFURL)
        }

        // バンドルの zip とコピー先の zip の修正日付を比較
        var needsUpdate = false
        if fm.fileExists(atPath: destZipURL.path) {
            if let bundleAttrs = try? fm.attributesOfItem(atPath: bundleZipURL.path),
               let destAttrs = try? fm.attributesOfItem(atPath: destZipURL.path),
               let bundleDate = bundleAttrs[.modificationDate] as? Date,
               let destDate = destAttrs[.modificationDate] as? Date,
               bundleDate > destDate {
                needsUpdate = true
            }
        } else {
            needsUpdate = true
        }

        guard needsUpdate else { return }

        // zip をコピー先にコピー
        try? fm.removeItem(at: destZipURL)
        do {
            try fm.copyItem(at: bundleZipURL, to: destZipURL)
        } catch {
            return
        }

        // 既存の rtfd を削除して zip を展開（ditto で拡張属性を保持）
        try? fm.removeItem(at: destRtfdURL)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        process.arguments = ["-x", "-k", destZipURL.path, destDir.path]
        try? process.run()
        process.waitUntilExit()
    }

    /// バンドル内の JeditTips.rtf.zip を Application Support にコピー・展開する
    private func updateTipsFileIfNeeded() {
        guard let bundleZipURL = Bundle.main.url(forResource: "JeditTips.rtf", withExtension: "zip"),
              let destRtfURL = tipsFileURL else { return }

        let fm = FileManager.default
        let destDir = destRtfURL.deletingLastPathComponent()
        let destZipURL = destDir.appendingPathComponent("JeditTips.rtf.zip")

        // ディレクトリを作成
        try? fm.createDirectory(at: destDir, withIntermediateDirectories: true)

        // バンドルの zip とコピー先の zip の修正日付を比較
        var needsUpdate = false
        if fm.fileExists(atPath: destZipURL.path) {
            if let bundleAttrs = try? fm.attributesOfItem(atPath: bundleZipURL.path),
               let destAttrs = try? fm.attributesOfItem(atPath: destZipURL.path),
               let bundleDate = bundleAttrs[.modificationDate] as? Date,
               let destDate = destAttrs[.modificationDate] as? Date,
               bundleDate > destDate {
                needsUpdate = true
            }
        } else {
            needsUpdate = true
        }

        guard needsUpdate else { return }

        // zip をコピー先にコピー
        try? fm.removeItem(at: destZipURL)
        do {
            try fm.copyItem(at: bundleZipURL, to: destZipURL)
        } catch {
            return
        }

        // 既存の rtf を削除して zip を展開（ditto で拡張属性を保持）
        try? fm.removeItem(at: destRtfURL)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        process.arguments = ["-x", "-k", destZipURL.path, destDir.path]
        try? process.run()
        process.waitUntilExit()
    }

    /// Help メニューに検索フィールドを追加する
    private func setupHelpSearchField() {
        guard let helpMenu = (NSApp.mainMenu?.item(withTitle: "Help") ?? NSApp.mainMenu?.item(withTitle: "ヘルプ"))?.submenu else { return }

        // macOS はタイトル "Help" のメニューを自動検出してシステム検索フィールドを追加する。
        // ダミーメニューを helpMenu に設定し、実際の Help メニューへのシステム干渉を防ぐ。
        NSApp.helpMenu = NSMenu(title: "DummyHelp")

        // システムが既に追加した項目（検索フィールド、セパレータ）があれば削除
        // ローカライズされたタイトルにも対応（日本語: "Jeditヘルプ"）
        while let firstItem = helpMenu.item(at: 0),
              firstItem.title != "Jedit Help",
              firstItem.title != "Jeditヘルプ" {
            helpMenu.removeItem(at: 0)
        }

        let searchField = NSSearchField(frame: NSRect(x: 0, y: 0, width: 220, height: 22))
        searchField.placeholderString = "Search Help".localized
        searchField.sendsSearchStringImmediately = false
        searchField.sendsWholeSearchString = true
        searchField.target = self
        searchField.action = #selector(helpSearchFieldAction(_:))
        searchField.font = .systemFont(ofSize: 14)
        searchField.controlSize = .regular

        // パディング用のコンテナビュー
        let container = NSView(frame: NSRect(x: 0, y: 0, width: 240, height: 36))
        searchField.frame = NSRect(x: 10, y: 4, width: 220, height: 28)
        container.addSubview(searchField)

        let searchItem = NSMenuItem()
        searchItem.view = container

        helpMenu.insertItem(searchItem, at: 0)
        helpMenu.insertItem(NSMenuItem.separator(), at: 1)

        // システムが提供していた「Appleにフィードバックを送信...」を追加
        helpMenu.addItem(NSMenuItem.separator())
        let feedbackItem = NSMenuItem(
            title: "Provide Feedback to Apple…".localized,
            action: #selector(openAppleFeedback(_:)),
            keyEquivalent: ""
        )
        feedbackItem.target = self
        helpMenu.addItem(feedbackItem)
    }

    @objc private func openAppleFeedback(_ sender: Any?) {
        NSWorkspace.shared.open(URL(string: "applefeedback://")!)
    }

    /// Help メニューの検索フィールドでリターンが押されたときのアクション
    @objc private func helpSearchFieldAction(_ sender: NSSearchField) {
        let searchText = sender.stringValue
        guard !searchText.isEmpty else { return }

        // メニューを閉じる
        sender.enclosingMenuItem?.menu?.cancelTracking()

        // 検索フィールドをクリア（次回表示時用）
        sender.stringValue = ""

        // メニュートラッキングが完全に終了してからドキュメントを開く
        DispatchQueue.main.async { [weak self] in
            self?.openHelpFile { wc in
                wc.showFindBarAndSearch(searchText)
            }
        }
    }

    /// ヘルプファイルを開き、表示設定を適用してからコールバックを呼ぶ
    private func openHelpFile(completion: ((EditorWindowController) -> Void)? = nil) {
        guard let helpURL = helpFileURL,
              FileManager.default.fileExists(atPath: helpURL.path) else { return }

        NSDocumentController.shared.openDocument(withContentsOf: helpURL, display: true) { document, _, error in
            if let error = error {
                NSApp.presentError(error)
                return
            }
            guard let doc = document as? Document,
                  let wc = doc.windowControllers.first as? EditorWindowController else { return }

            // ヘルプはタブ化しない（システム設定が「書類をタブで開く」でも独立ウィンドウで開く）
            if let helpWindow = wc.window {
                helpWindow.tabbingMode = .disallowed
                helpWindow.tabbingIdentifier = "JeditHelp"
                // openDocument(display: true) のタイミングで既に他ウィンドウのタブとして
                // 合流していた場合は切り離す
                if helpWindow.tabbedWindows != nil, helpWindow.tabbedWindows!.count > 1 {
                    helpWindow.moveTabToNewWindow(nil)
                }
                // タブ化スキップによって保存フレームが適用されなかった場合に備えて再適用する
                wc.applyWindowFrameFromPreset()
            }

            // 初回オープン時のみヘルプ用表示設定を適用
            let isFirstOpen = doc.presetData?.view.preventEditing != true
            if isFirstOpen {
                doc.presetData?.view.preventEditing = true
                wc.setAllTextViewsEditable(false)
                wc.window?.toolbar?.isVisible = false
                if doc.presetData?.view.showInspectorBar == true {
                    wc.toggleInspectorBar(nil)
                }
                wc.setRulerHide(nil)
                wc.hideLineNumbers(nil)
            }

            // ウィンドウ表示・レイアウト完了を待ってから completion を実行
            wc.window?.makeKeyAndOrderFront(nil)
            DispatchQueue.main.async {
                completion?(wc)
            }
        }
    }

    /// Help > Jedit Help メニューアクション
    /// Application Support 内のヘルプファイルを開く
    @IBAction func openJeditHelp(_ sender: Any?) {
        openHelpFile { _ in
            // Jedit-open ではヘルプのブックマークパネルを自動表示する。
            // Jedit Pro ではヘルプ閲覧の妨げになるため自動表示しない。
            #if !JEDIT_PRO
            let bpc = BookmarkPanelController.shared
            if !bpc.isPanelVisible {
                bpc.showPanel()
            }
            #endif
        }
    }

    /// Help > Jedit Support Page メニューアクション
    /// ユーザーの言語設定に応じたサポートページを開く。
    /// Pro では Jedit Pro 専用のサポートページ (Jedit-Pro-docs) を開く。
    /// メニュー項目のタイトルも Pro 側で "Jedit Pro サポートページ" に差し替えている
    /// (ProFeatureRegistration.swift の rebrandAppMenuForPro を参照)。
    @IBAction func openJeditSupportPage(_ sender: Any?) {
        let isJapanese = Locale.preferredLanguages.first?.hasPrefix("ja") ?? false
        #if JEDIT_PRO
        let urlString = isJapanese
            ? "https://cometheart314.github.io/Jedit-Pro-docs/ja/"
            : "https://cometheart314.github.io/Jedit-Pro-docs/en/"
        #else
        let urlString = isJapanese
            ? "https://cometheart314.github.io/Jedit-open/ja/"
            : "https://cometheart314.github.io/Jedit-open/en/"
        #endif
        if let url = URL(string: urlString) {
            NSWorkspace.shared.open(url)
        }
    }

    /// Help > Jedit's Tips メニューアクション
    /// Application Support 内の Tips ファイルを開く
    @IBAction func openJeditTips(_ sender: Any?) {
        guard let tipsURL = tipsFileURL,
              FileManager.default.fileExists(atPath: tipsURL.path) else { return }

        NSDocumentController.shared.openDocument(withContentsOf: tipsURL, display: true) { document, _, error in
            if let error = error {
                NSApp.presentError(error)
                return
            }
            guard let doc = document as? Document,
                  let wc = doc.windowControllers.first as? EditorWindowController else { return }

            // 初回オープン時のみ読み取り専用表示設定を適用
            let isFirstOpen = doc.presetData?.view.preventEditing != true
            if isFirstOpen {
                doc.presetData?.view.preventEditing = true
                wc.setAllTextViewsEditable(false)
                wc.window?.toolbar?.isVisible = false
                if doc.presetData?.view.showInspectorBar == true {
                    wc.toggleInspectorBar(nil)
                }
                wc.setRulerHide(nil)
                wc.hideLineNumbers(nil)
            }

            wc.window?.makeKeyAndOrderFront(nil)
        }
    }

    // MARK: - NSMenuItemValidation

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        if menuItem.action == #selector(newDocumentWithPreset(_:))
            || menuItem.action == #selector(newTabWithPreset(_:)) {
            return true
        }
        if menuItem.action == #selector(newDocumentFromClipboard(_:))
            || menuItem.action == #selector(newTabFromClipboard(_:)) {
            return clipboardHasPasteableContent()
        }
        if menuItem.action == #selector(showDocumentInfo(_:)) {
            // パネルが表示中ならチェックマークを付ける
            menuItem.state = DocumentInfoPanelController.shared.isPanelVisible ? .on : .off
            return true
        }
        if menuItem.action == #selector(showBookmarkPanel(_:)) {
            // パネルが表示中ならチェックマークを付ける
            menuItem.state = BookmarkPanelController.shared.isPanelVisible ? .on : .off
            return true
        }
        if menuItem.action == #selector(showStyleInfoPanel(_:)) {
            menuItem.state = StyleInfoPanelController.shared.isPanelVisible ? .on : .off
            return true
        }
        return true
    }
}

// MARK: - NSMenuDelegate (Share 差し替え)

/// Share サブメニュー項目の representedObject。
/// NSSharingService と一時ファイル URL のペア。
private final class ShareInvocation {
    let service: NSSharingService
    let fileURL: URL
    init(service: NSSharingService, fileURL: URL) {
        self.service = service
        self.fileURL = fileURL
    }
}

extension AppDelegate: NSMenuDelegate {
    private static let customShareItemID = "menu.file.share.custom"

    /// 2 つの menuWillOpen をハンドルする:
    ///   1. File メニュー: macOS 自動追加 Share を自前項目に差し替え
    ///   2. 自前 Share サブメニュー: 一時ファイルを書き出して NSSharingService を列挙
    func menuWillOpen(_ menu: NSMenu) {
        if menu === customShareSubmenu {
            populateCustomShareSubmenu(menu)
            return
        }
        guard let mainMenu = NSApp.mainMenu,
              let fileMenu = (mainMenu.item(withTitle: "File") ?? mainMenu.item(withTitle: "ファイル"))?.submenu,
              menu === fileMenu else { return }
        replaceAutoShareMenuItem(in: fileMenu)
    }

    private func replaceAutoShareMenuItem(in fileMenu: NSMenu) {
        for item in fileMenu.items {
            if item.identifier?.rawValue == AppDelegate.customShareItemID { return }
        }
        for (index, item) in fileMenu.items.enumerated() {
            let title = item.submenu?.title ?? item.title
            guard title == "Share" || title == "Share…" || title == "Share..." ||
                  title == "共有" || title == "共有…" || title == "共有..." else { continue }
            fileMenu.removeItem(at: index)
            let customItem = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            customItem.image = NSImage(systemSymbolName: "square.and.arrow.up.on.square",
                                       accessibilityDescription: nil)
            customItem.identifier = NSUserInterfaceItemIdentifier(AppDelegate.customShareItemID)
            let submenu = NSMenu(title: title)
            submenu.autoenablesItems = false
            submenu.delegate = self
            customItem.submenu = submenu
            customShareSubmenu = submenu
            fileMenu.insertItem(customItem, at: index)
            return
        }
    }

    /// 自前 Share サブメニューを毎回ビルドする。
    /// 現在書類を一時ファイルに書き出し、その URL に対する NSSharingService を列挙する。
    private func populateCustomShareSubmenu(_ menu: NSMenu) {
        menu.removeAllItems()
        guard let document = NSDocumentController.shared.currentDocument as? Document else {
            addDisabledPlaceholder(menu, title: "No Document".localized)
            return
        }
        let tempURL: URL
        do {
            tempURL = try writeShareableTempFile(for: document)
        } catch {
            addDisabledPlaceholder(menu, title: error.localizedDescription)
            return
        }
        let services = NSSharingService.sharingServices(forItems: [tempURL])
        if services.isEmpty {
            addDisabledPlaceholder(menu, title: "No Sharing Services Available".localized)
            return
        }
        for service in services {
            let item = NSMenuItem(title: service.title,
                                  action: #selector(performSharingService(_:)),
                                  keyEquivalent: "")
            item.target = self
            item.image = service.image
            item.representedObject = ShareInvocation(service: service, fileURL: tempURL)
            menu.addItem(item)
        }
    }

    private func addDisabledPlaceholder(_ menu: NSMenu, title: String) {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.isEnabled = false
        menu.addItem(item)
    }

    @objc func performSharingService(_ sender: NSMenuItem) {
        guard let invocation = sender.representedObject as? ShareInvocation else { return }
        invocation.service.perform(withItems: [invocation.fileURL])
    }

    /// 書類の documentType に応じた拡張子で一時ファイルを書き出す。
    /// 一時ディレクトリは Jedit-Share-<UUID>/<displayName>.<ext>。
    private func writeShareableTempFile(for document: Document) throws -> URL {
        let typeName: String
        let pathExtension: String
        switch document.documentType {
        case .rtf:
            typeName = "public.rtf"
            pathExtension = "rtf"
        case .rtfd:
            typeName = "com.apple.rtfd"
            pathExtension = "rtfd"
        case .plain:
            typeName = "public.plain-text"
            pathExtension = document.presetData?.format.fileExtension.isEmpty == false
                ? document.presetData!.format.fileExtension : "txt"
        default:
            typeName = "public.rtf"
            pathExtension = "rtf"
        }
        let rawName = document.displayName ?? "Untitled"
        let baseName = (rawName as NSString).deletingPathExtension
        let safeName = baseName.isEmpty ? "Untitled" : baseName
        let fileName = safeName + "." + pathExtension

        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("Jedit-Share-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        let tempURL = tempDir.appendingPathComponent(fileName)

        if document.documentType == .rtfd {
            let wrapper = try document.fileWrapper(ofType: typeName)
            try wrapper.write(to: tempURL, options: [], originalContentsURL: nil)
        } else {
            let data = try document.data(ofType: typeName)
            try data.write(to: tempURL)
        }
        return tempURL
    }
}

