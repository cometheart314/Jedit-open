//
//  GeneralPreferencesViewController.swift
//  Jedit-open
//
//  Created by 松本慧 on 2025/12/29.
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
import ServiceManagement
import UniformTypeIdentifiers

// MARK: - GeneralPreferencesViewController

class GeneralPreferencesViewController: NSViewController {

    /// Pro 版が「詳細」タブに追加の行を差し込むための拡張点。
    /// viewDidLoad の末尾で呼ばれる。引数は本コントローラ自身。Pro 側は
    /// 必要に応じて view 階層をたどって NSTabView の "advanced" タブに
    /// サブビューを追加する。
    static var advancedTabAddonInstaller: ((GeneralPreferencesViewController) -> Void)?

    /// Pro が「詳細」タブに差し込んだ追加行。共通側の最下段 (「入力中は自動保存しない」の
    /// 説明文) の下へ積み直すために保持する。
    private var advancedTabAddonRows: [NSView] = []

    /// 説明文とその下のアドオン行のあいだの視覚的な間隔。
    private static let advancedTabNoteGap: CGFloat = 12

    /// アドオン行どうしの間隔 (タブ内の他の行と同じピッチ)。
    private static let advancedTabRowGap: CGFloat = 8

    /// Pro 版が「詳細」タブに追加した行を登録する。
    ///
    /// 登録された行は共通側の最下段 (説明文) の下へ順に積み直される。y 座標は
    /// 共通側が決めるので、Pro 側は frame の x / 幅 / 高さだけ与えればよい。
    /// 説明文の行数はウインドウ幅と訳文で変わるため、位置を直書きすると必ずずれる。
    func addAdvancedTabAddonRow(_ row: NSView) {
        advancedTabAddonRows.append(row)
        layoutAdvancedTabNotes()
    }

    @IBOutlet weak var autoStartCheckBox: NSButton!
    @IBOutlet weak var startupOptionPopupButton: NSPopUpButton!
    @IBOutlet weak var appearancePopupButton: NSPopUpButton!
    @IBOutlet weak var richTextAlwaysUsesLightModeCheckBox: NSButton!
    @IBOutlet weak var dateFormatPopupButton: NSPopUpButton!
    @IBOutlet weak var endMarginPopupButton: NSPopUpButton!
    @IBOutlet weak var timeFormatPopupButton: NSPopUpButton!
    @IBOutlet weak var dateFormatField: NSTextField!  // プレビュー表示、カスタム時のみ編集可能
    @IBOutlet weak var timeFormatField: NSTextField!  // プレビュー表示、カスタム時のみ編集可能

    // Advanced Options
    @IBOutlet weak var openMarkdownAsPlainTextCheckBox: NSButton!
    @IBOutlet weak var useSaveAsCheckBox: NSButton!
    @IBOutlet weak var disableAutosaveWhileTypingCheckBox: NSButton!
    @IBOutlet weak var disableAutosaveWhileTypingNoteLabel: NSTextField!
    @IBOutlet weak var lineCursorCheckBox: NSButton!
    @IBOutlet weak var lineCursorColorPopupButton: NSPopUpButton!
    @IBOutlet weak var lineCursorColorLabel: NSTextField!

    // Text Editing Options
    @IBOutlet weak var checkSpellingAsYouTypeCheckBox: NSButton!
    @IBOutlet weak var checkGrammarWithSpellingCheckBox: NSButton!
    @IBOutlet weak var dataDetectorsCheckBox: NSButton!
    @IBOutlet weak var smartLinksCheckBox: NSButton!
    @IBOutlet weak var smartSeparationCheckBox: NSButton!
    @IBOutlet weak var smartCopyPasteCheckBox: NSButton!
    @IBOutlet weak var richTextSubstitutionsCheckBox: NSButton!
    @IBOutlet weak var textReplacementsCheckBox: NSButton!
    @IBOutlet weak var smartQuotesCheckBox: NSButton!
    @IBOutlet weak var smartDashesCheckBox: NSButton!
    @IBOutlet weak var correctSpellingAutomaticallyCheckBox: NSButton!

    private let defaults = UserDefaults.standard

    override func viewDidLoad() {
        super.viewDidLoad()
        setupDateTimeFormatMenus()
        setupLineCursorColorMenu()
        loadPreferences()
        layoutAdvancedTabNotes()
        installFindFieldFontRow()
        Self.advancedTabAddonInstaller?(self)
    }

    deinit {
        // フォントパネルのターゲットが自身のまま残るとダングリングポインタになる
        let fontManager = NSFontManager.shared
        if fontManager.target === self {
            fontManager.target = nil
        }
        if let observer = findFieldFontObserver {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    override func viewDidLayout() {
        super.viewDidLayout()
        // 説明文は幅追従なので、ウインドウ幅が変われば行数 = 高さも変わる。
        // 下に続くアドオン行もまとめて置き直す。
        layoutAdvancedTabNotes()
    }

    // MARK: - Setup

    /// 「入力中は自動保存しない」の説明文を実際の行数ぶんの高さに詰め、
    /// その下に続くアドオン行 (Pro の「青空文庫形式のルビを有効にする」) を積み直す。
    ///
    /// 説明文の行数は訳文の長さとウインドウ幅で変わる。XIB の高さのまま固定すると、
    /// 行数が少ない言語では下に大きな空きができ、多い言語では文字が切れる。
    /// 上端を固定したまま下端だけを実際の高さに合わせ、続く行はその下端からの
    /// 相対位置で置くことで、どの言語でもどの幅でも間隔が揃う。
    ///
    /// 説明文は XIB で幅追従 (widthSizable) にしてある。幅を固定すると、パネルを
    /// 狭めたときに枠からはみ出して文字が切れる。
    private func layoutAdvancedTabNotes() {
        guard let label = disableAutosaveWhileTypingNoteLabel else { return }
        let frame = label.frame
        let fittingBounds = NSRect(x: 0, y: 0, width: frame.width, height: .greatestFiniteMagnitude)
        let fittingHeight = label.cell?.cellSize(forBounds: fittingBounds).height ?? frame.height
        // 異常値でアドオン行が下のボタン群 (書き出す / 読み込む / 工場出荷時) に
        // かぶらないよう上下に歯止めをかける
        let height = min(max(ceil(fittingHeight), 16), 84)
        if label.frame.height != height {
            label.frame = NSRect(x: frame.origin.x, y: frame.maxY - height,
                                 width: frame.width, height: height)
        }

        var top = label.frame.minY - Self.advancedTabNoteGap
        for row in advancedTabAddonRows {
            let rowFrame = NSRect(x: row.frame.origin.x, y: top - row.frame.height,
                                  width: row.frame.width, height: row.frame.height)
            if row.frame != rowFrame {
                row.frame = rowFrame
            }
            top = rowFrame.minY - Self.advancedTabRowGap
        }
    }

    private func setupDateTimeFormatMenus() {
        // Date Format Popup
        dateFormatPopupButton?.removeAllItems()
        for i in 0..<CalendarDateHelper.numberOfDateTypes {
            let name = CalendarDateHelper.nameOfDateType(i)
            dateFormatPopupButton?.addItem(withTitle: name)
            dateFormatPopupButton?.lastItem?.tag = i
        }

        // Time Format Popup
        timeFormatPopupButton?.removeAllItems()
        for i in 0..<CalendarDateHelper.numberOfTimeTypes {
            let name = CalendarDateHelper.nameOfTimeType(i)
            timeFormatPopupButton?.addItem(withTitle: name)
            timeFormatPopupButton?.lastItem?.tag = i
        }
    }

    /// ラインカーソル色ポップアップの各項目に色見本を付ける。
    /// 項目そのもの (タイトルと tag) は XIB 側にあるので、ここでは画像だけを足す。
    /// tag は LineCursorColor.rawValue と一致している前提。
    private func setupLineCursorColorMenu() {
        guard let popup = lineCursorColorPopupButton else { return }
        for item in popup.itemArray {
            guard let color = LineCursorColor(rawValue: item.tag) else { continue }
            item.image = Self.colorSwatchImage(for: color)
        }
    }

    /// メニュー項目用の色見本 (角丸の小さな塗り + 枠線)。
    /// gray (デフォルト) は挿入ポイント色を薄く敷く従来動作なので、
    /// それを模した薄いグレーで描く。
    private static func colorSwatchImage(for color: LineCursorColor) -> NSImage {
        let size = NSSize(width: 14, height: 14)
        let image = NSImage(size: size)
        image.lockFocus()
        let rect = NSRect(origin: .zero, size: size).insetBy(dx: 1, dy: 1)
        let path = NSBezierPath(roundedRect: rect, xRadius: 3, yRadius: 3)
        let fill: NSColor
        switch color {
        case .gray:
            fill = NSColor(srgbRed: 0.62, green: 0.62, blue: 0.62, alpha: 1.0)
        default:
            // 実際の描画は薄い帯なので、見本も白地に重ねた見えかたに寄せる。
            fill = NSColor.white.blended(withFraction: 0.55,
                                         of: color.swatchBaseColor) ?? color.swatchBaseColor
        }
        fill.setFill()
        path.fill()
        NSColor.separatorColor.setStroke()
        path.lineWidth = 1
        path.stroke()
        image.unlockFocus()
        image.isTemplate = false
        return image
    }

    private func updateDateFormatDisplay() {
        let selectedTag = dateFormatPopupButton?.selectedTag() ?? 0
        let isCustom = selectedTag == CalendarDateHelper.DateFormatType.custom.rawValue

        if isCustom {
            // カスタムフォーマットの場合は保存されているフォーマット文字列を表示（編集可能）
            let customFormat = defaults.string(forKey: UserDefaults.Keys.customDateFormat) ?? "yyyy-MM-dd"
            dateFormatField?.stringValue = customFormat
            dateFormatField?.isEditable = true
            dateFormatField?.isSelectable = true
            dateFormatField?.drawsBackground = true
            dateFormatField?.isBezeled = true
        } else {
            // 通常フォーマットの場合はプレビューを表示（編集不可）
            let preview = CalendarDateHelper.descriptionOfDateType(selectedTag)
            dateFormatField?.stringValue = preview
            dateFormatField?.isEditable = false
            dateFormatField?.isSelectable = false
            dateFormatField?.drawsBackground = false
            dateFormatField?.isBezeled = false
        }
    }

    private func updateTimeFormatDisplay() {
        let selectedTag = timeFormatPopupButton?.selectedTag() ?? 0
        let isCustom = selectedTag == CalendarDateHelper.TimeFormatType.custom.rawValue

        if isCustom {
            // カスタムフォーマットの場合は保存されているフォーマット文字列を表示（編集可能）
            let customFormat = defaults.string(forKey: UserDefaults.Keys.customTimeFormat) ?? "HH:mm:ss"
            timeFormatField?.stringValue = customFormat
            timeFormatField?.isEditable = true
            timeFormatField?.isSelectable = true
            timeFormatField?.drawsBackground = true
            timeFormatField?.isBezeled = true
        } else {
            // 通常フォーマットの場合はプレビューを表示（編集不可）
            let preview = CalendarDateHelper.descriptionOfTimeType(selectedTag)
            timeFormatField?.stringValue = preview
            timeFormatField?.isEditable = false
            timeFormatField?.isSelectable = false
            timeFormatField?.drawsBackground = false
            timeFormatField?.isBezeled = false
        }
    }

    /// UserDefaultsから設定を読み込んでUIに反映
    private func loadPreferences() {
        // Markdown
        let openMarkdownAsPlainText = defaults.bool(forKey: UserDefaults.Keys.openMarkdownAsPlainText)
        openMarkdownAsPlainTextCheckBox?.state = openMarkdownAsPlainText ? .on : .off

        // Save As
        let useSaveAs = defaults.bool(forKey: UserDefaults.Keys.useSaveAs)
        useSaveAsCheckBox?.state = useSaveAs ? .on : .off

        // 自動保存
        let disableAutosaveWhileTyping = defaults.bool(forKey: UserDefaults.Keys.disableAutosaveWhileTyping)
        disableAutosaveWhileTypingCheckBox?.state = disableAutosaveWhileTyping ? .on : .off

        // Line Cursor
        let lineCursor = defaults.bool(forKey: UserDefaults.Keys.lineCursorEnabled)
        lineCursorCheckBox?.state = lineCursor ? .on : .off
        lineCursorColorPopupButton?.selectItem(withTag: LineCursorColor.current.rawValue)
        updateLineCursorColorControlsEnabled()

        // Auto Start at Login
        let autoStart = defaults.bool(forKey: UserDefaults.Keys.autoStartOption)
        autoStartCheckBox?.state = autoStart ? .on : .off

        // Startup Option (0: Do Nothing, 1: Open New Document, 2: Show Open Panel)
        let startupOption = defaults.integer(forKey: UserDefaults.Keys.startupOption)
        startupOptionPopupButton?.selectItem(withTag: startupOption)

        // Appearance (0: System, 1: Light, 2: Dark)
        let appearanceOption = defaults.integer(forKey: UserDefaults.Keys.appearanceOption)
        appearancePopupButton?.selectItem(withTag: appearanceOption)

        // Rich Text Always Uses Light Mode
        let richTextLightMode = defaults.bool(forKey: UserDefaults.Keys.richTextAlwaysUsesLightMode)
        richTextAlwaysUsesLightModeCheckBox?.state = richTextLightMode ? .on : .off

        // Date Format
        let dateFormatType = defaults.integer(forKey: UserDefaults.Keys.dateFormatType)
        dateFormatPopupButton?.selectItem(withTag: dateFormatType)
        updateDateFormatDisplay()

        // Time Format
        let timeFormatType = defaults.integer(forKey: UserDefaults.Keys.timeFormatType)
        timeFormatPopupButton?.selectItem(withTag: timeFormatType)
        updateTimeFormatDisplay()

        // End Margin (文末の余白)
        endMarginPopupButton?.selectItem(withTag: Self.endMarginTag(for: defaults.double(forKey: UserDefaults.Keys.marginForDocumentEnd)))

        // Text Editing Options
        checkSpellingAsYouTypeCheckBox?.state = defaults.bool(forKey: UserDefaults.Keys.checkSpellingAsYouType) ? .on : .off
        checkGrammarWithSpellingCheckBox?.state = defaults.bool(forKey: UserDefaults.Keys.checkGrammarWithSpelling) ? .on : .off
        dataDetectorsCheckBox?.state = defaults.bool(forKey: UserDefaults.Keys.dataDetectors) ? .on : .off
        smartLinksCheckBox?.state = defaults.bool(forKey: UserDefaults.Keys.smartLinks) ? .on : .off
        smartSeparationCheckBox?.state = defaults.bool(forKey: UserDefaults.Keys.smartSeparationEnglishJapanese) ? .on : .off
        smartCopyPasteCheckBox?.state = defaults.bool(forKey: UserDefaults.Keys.smartCopyPaste) ? .on : .off

        // Rich Text Substitutions
        // オン: 以下の置換オプションはリッチテキストのみに適用
        // オフ: 以下の置換オプションはプレーンテキストにも適用
        let richTextSubstitutionsEnabled = defaults.bool(forKey: UserDefaults.Keys.richTextSubstitutionsEnabled)
        richTextSubstitutionsCheckBox?.state = richTextSubstitutionsEnabled ? .on : .off
        textReplacementsCheckBox?.state = defaults.bool(forKey: UserDefaults.Keys.textReplacements) ? .on : .off
        smartQuotesCheckBox?.state = defaults.bool(forKey: UserDefaults.Keys.smartQuotes) ? .on : .off
        smartDashesCheckBox?.state = defaults.bool(forKey: UserDefaults.Keys.smartDashes) ? .on : .off
        correctSpellingAutomaticallyCheckBox?.state = defaults.bool(forKey: UserDefaults.Keys.correctSpellingAutomatically) ? .on : .off
    }

    @IBAction func autoStartCheckBoxClicked(_ sender: Any) {
        guard let button = sender as? NSButton else { return }
        let isOn = button.state == .on

        do {
            if isOn {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            defaults.set(isOn, forKey: UserDefaults.Keys.autoStartOption)
        } catch {
            // エラー時はチェック状態を元に戻す
            button.state = isOn ? .off : .on

            // ユーザーにアラートを表示
            let alert = NSAlert()
            alert.messageText = "Login Item Error"
            alert.informativeText = "Could not configure login item. This feature requires the app to be properly signed and sandboxed.\n\nError: \(error.localizedDescription)"
            alert.alertStyle = .warning
            alert.addButton(withTitle: "OK")
            if let window = self.view.window {
                alert.beginSheetModal(for: window, completionHandler: nil)
            } else {
                alert.runModal()
            }
        }
    }

    @IBAction func startupOptionSelected(_ sender: Any) {
        guard let popup = sender as? NSPopUpButton else { return }
        let selectedTag = popup.selectedTag()
        defaults.set(selectedTag, forKey: UserDefaults.Keys.startupOption)
    }

    @IBAction func appearancePopupSelected(_ sender: Any) {
        guard let popup = sender as? NSPopUpButton else { return }
        let selectedTag = popup.selectedTag()
        defaults.set(selectedTag, forKey: UserDefaults.Keys.appearanceOption)

        // 外観を即座に適用
        AppDelegate.applyAppearance(selectedTag)
    }

    /// ポップアップの tag (0/1/2) と、保存する割合 (0 / 0.25 / 0.5) の対応。
    private static let endMarginRatios: [Int: Double] = [0: 0.0, 1: 0.25, 2: 0.5]

    /// 保存された割合に対応するポップアップの tag。既定値以外が入っていても最も近いものを選ぶ。
    private static func endMarginTag(for ratio: Double) -> Int {
        if ratio > 0.4 { return 2 }
        if ratio > 0.2 { return 1 }
        return 0
    }

    @IBAction func endMarginPopupSelected(_ sender: Any) {
        guard let popup = sender as? NSPopUpButton else { return }
        let ratio = Self.endMarginRatios[popup.selectedTag()] ?? 0.0
        defaults.set(ratio, forKey: UserDefaults.Keys.marginForDocumentEnd)
        NotificationCenter.default.post(name: .endMarginPreferenceDidChange, object: nil)
    }

    @IBAction func richTextAlwaysUsesLightModeChanged(_ sender: Any) {
        guard let checkBox = sender as? NSButton else { return }
        let isOn = checkBox.state == .on
        defaults.set(isOn, forKey: UserDefaults.Keys.richTextAlwaysUsesLightMode)

        // 開いているすべてのリッチテキストドキュメントに即座に適用
        NotificationCenter.default.post(
            name: NSNotification.Name("RichTextLightModeSettingChanged"),
            object: nil
        )
    }

    @IBAction func dateFormatPopupSelected(_ sender: Any) {
        guard let popup = sender as? NSPopUpButton else { return }
        let selectedTag = popup.selectedTag()
        defaults.set(selectedTag, forKey: UserDefaults.Keys.dateFormatType)
        updateDateFormatDisplay()
    }

    @IBAction func timeFormatPopupSelected(_ sender: Any) {
        guard let popup = sender as? NSPopUpButton else { return }
        let selectedTag = popup.selectedTag()
        defaults.set(selectedTag, forKey: UserDefaults.Keys.timeFormatType)
        updateTimeFormatDisplay()
    }

    @IBAction func dateFormatFieldChanged(_ sender: Any) {
        guard let field = sender as? NSTextField else { return }
        let format = field.stringValue
        defaults.set(format, forKey: UserDefaults.Keys.customDateFormat)
    }

    @IBAction func timeFormatFieldChanged(_ sender: Any) {
        guard let field = sender as? NSTextField else { return }
        let format = field.stringValue
        defaults.set(format, forKey: UserDefaults.Keys.customTimeFormat)
    }

    // MARK: - Text Editing Options Actions

    @IBAction func checkSpellingAsYouTypeClicked(_ sender: Any) {
        guard let button = sender as? NSButton else { return }
        let isOn = button.state == .on
        defaults.set(isOn, forKey: UserDefaults.Keys.checkSpellingAsYouType)
        applyTextEditingSettingsToAllWindows()
    }

    @IBAction func checkGrammarWithSpellingClicked(_ sender: Any) {
        guard let button = sender as? NSButton else { return }
        let isOn = button.state == .on
        defaults.set(isOn, forKey: UserDefaults.Keys.checkGrammarWithSpelling)
        applyTextEditingSettingsToAllWindows()
    }

    @IBAction func dataDetectorsClicked(_ sender: Any) {
        guard let button = sender as? NSButton else { return }
        let isOn = button.state == .on
        defaults.set(isOn, forKey: UserDefaults.Keys.dataDetectors)
        applyTextEditingSettingsToAllWindows()
    }

    @IBAction func smartLinksClicked(_ sender: Any) {
        guard let button = sender as? NSButton else { return }
        let isOn = button.state == .on
        defaults.set(isOn, forKey: UserDefaults.Keys.smartLinks)
        applyTextEditingSettingsToAllWindows()
    }

    @IBAction func smartSeparationClicked(_ sender: Any) {
        guard let button = sender as? NSButton else { return }
        let isOn = button.state == .on
        defaults.set(isOn, forKey: UserDefaults.Keys.smartSeparationEnglishJapanese)
        applyTextEditingSettingsToAllWindows()
    }

    @IBAction func smartCopyPasteClicked(_ sender: Any) {
        guard let button = sender as? NSButton else { return }
        let isOn = button.state == .on
        defaults.set(isOn, forKey: UserDefaults.Keys.smartCopyPaste)
        applyTextEditingSettingsToAllWindows()
    }

    @IBAction func richTextSubstitutionsClicked(_ sender: Any) {
        guard let button = sender as? NSButton else { return }
        let isOn = button.state == .on
        defaults.set(isOn, forKey: UserDefaults.Keys.richTextSubstitutionsEnabled)
        applyTextEditingSettingsToAllWindows()
    }

    @IBAction func textReplacementsClicked(_ sender: Any) {
        guard let button = sender as? NSButton else { return }
        let isOn = button.state == .on
        defaults.set(isOn, forKey: UserDefaults.Keys.textReplacements)
        applyTextEditingSettingsToAllWindows()
    }

    @IBAction func smartQuotesClicked(_ sender: Any) {
        guard let button = sender as? NSButton else { return }
        let isOn = button.state == .on
        defaults.set(isOn, forKey: UserDefaults.Keys.smartQuotes)
        applyTextEditingSettingsToAllWindows()
    }

    @IBAction func smartDashesClicked(_ sender: Any) {
        guard let button = sender as? NSButton else { return }
        let isOn = button.state == .on
        defaults.set(isOn, forKey: UserDefaults.Keys.smartDashes)
        applyTextEditingSettingsToAllWindows()
    }

    @IBAction func correctSpellingAutomaticallyClicked(_ sender: Any) {
        guard let button = sender as? NSButton else { return }
        let isOn = button.state == .on
        defaults.set(isOn, forKey: UserDefaults.Keys.correctSpellingAutomatically)
        applyTextEditingSettingsToAllWindows()
    }

    // MARK: - Advanced Options Actions

    @IBAction func openMarkdownAsPlainTextClicked(_ sender: Any) {
        guard let button = sender as? NSButton else { return }
        let isOn = button.state == .on
        defaults.set(isOn, forKey: UserDefaults.Keys.openMarkdownAsPlainText)
    }

    @IBAction func useSaveAsClicked(_ sender: Any) {
        guard let button = sender as? NSButton else { return }
        let isOn = button.state == .on
        defaults.set(isOn, forKey: UserDefaults.Keys.useSaveAs)
    }

    /// 「入力中は自動保存しない」の切り替え。
    /// オンにするときだけ確認する (クラッシュ時に失われる変更が生まれるため)。
    /// オフに戻す操作は安全側なので確認しない。
    @IBAction func disableAutosaveWhileTypingClicked(_ sender: Any) {
        guard let button = sender as? NSButton else { return }
        let isOn = button.state == .on
        guard isOn, let window = view.window else {
            applyDisableAutosaveWhileTyping(isOn)
            return
        }

        let alert = NSAlert()
        alert.messageText = NSLocalizedString("Turn off autosaving while typing?", comment: "")
        alert.informativeText = NSLocalizedString("If the app crashes or is force-quit, changes made since the last save will be lost, and fewer versions will be kept in Revert To > Browse All Versions. Documents are still saved automatically when you close them or quit the app.", comment: "")
        alert.alertStyle = .warning
        alert.addButton(withTitle: NSLocalizedString("Turn Off Autosaving", comment: ""))
        alert.addButton(withTitle: NSLocalizedString("Cancel", comment: ""))
        // Return で危険側を選ばせない (既定ボタンをキャンセルにする)
        alert.buttons[0].keyEquivalent = ""
        alert.buttons[1].keyEquivalent = "\r"

        alert.beginSheetModal(for: window) { response in
            if response == .alertFirstButtonReturn {
                self.applyDisableAutosaveWhileTyping(true)
            } else {
                button.state = .off
            }
        }
    }

    private func applyDisableAutosaveWhileTyping(_ isOn: Bool) {
        defaults.set(isOn, forKey: UserDefaults.Keys.disableAutosaveWhileTyping)
        // 開いている書類の「未保存」ドットを即座に実状態へ合わせる
        for case let document as Document in NSDocumentController.shared.documents {
            document.updateWindowEditedIndicator()
        }
    }

    @IBAction func lineCursorClicked(_ sender: Any) {
        guard let button = sender as? NSButton else { return }
        let isOn = button.state == .on
        defaults.set(isOn, forKey: UserDefaults.Keys.lineCursorEnabled)
        updateLineCursorColorControlsEnabled()
        // 開いているすべてのテキストビューを再描画させる。
        NotificationCenter.default.post(name: .lineCursorPreferenceDidChange, object: nil)
    }

    @IBAction func lineCursorColorSelected(_ sender: Any) {
        guard let popup = sender as? NSPopUpButton else { return }
        defaults.set(popup.selectedTag(), forKey: UserDefaults.Keys.lineCursorColor)
        // 開いているすべてのテキストビューを新しい色で描き直させる。
        NotificationCenter.default.post(name: .lineCursorPreferenceDidChange, object: nil)
    }

    /// ラインカーソルがオフのときは色指定を触れないようにする。
    private func updateLineCursorColorControlsEnabled() {
        let isOn = lineCursorCheckBox?.state == .on
        lineCursorColorPopupButton?.isEnabled = isOn
        lineCursorColorLabel?.textColor = isOn ? .labelColor : .disabledControlTextColor
    }

    // MARK: - Find Field Font

    /// 現在の検索欄フォントを表示するラベル。
    private var findFieldFontValueLabel: NSTextField?
    private var findFieldFontResetButton: NSButton?
    private var findFieldFontObserver: NSObjectProtocol?

    /// 「詳細」タブに「検索欄のフォント」の行を足す。
    ///
    /// XIB には置かず、Pro のアドオン行と同じ仕組み (addAdvancedTabAddonRow) で
    /// 説明文の下に積む。説明文の高さは訳文とウインドウ幅で変わるため。
    private func installFindFieldFontRow() {
        guard let advancedTab = disableAutosaveWhileTypingNoteLabel?.superview else { return }

        let titleLabel = NSTextField(labelWithString: "Find field font:".localized)
        let valueLabel = NSTextField(labelWithString: "")
        valueLabel.lineBreakMode = .byTruncatingMiddle
        valueLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let changeButton = NSButton(title: "Change…".localized, target: self,
                                    action: #selector(changeFindFieldFontClicked(_:)))
        let resetButton = NSButton(title: "Reset".localized, target: self,
                                   action: #selector(resetFindFieldFontClicked(_:)))

        let row = NSStackView()
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 8
        row.setViews([titleLabel, valueLabel, changeButton, resetButton], in: .leading)
        // y 座標は layoutAdvancedTabNotes() が決める。タブ内の他の項目と同じく
        // 左上に固定する (fixedFrame + flexibleMaxX / flexibleMinY)。
        row.translatesAutoresizingMaskIntoConstraints = true
        row.frame = NSRect(x: 20, y: 0, width: 620, height: 24)
        row.autoresizingMask = [.maxXMargin, .minYMargin]
        advancedTab.addSubview(row)

        findFieldFontValueLabel = valueLabel
        findFieldFontResetButton = resetButton
        updateFindFieldFontDisplay()
        addAdvancedTabAddonRow(row)

        // 設定は UserDefaults に直接入るので、変更もそこから拾う
        findFieldFontObserver = NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.updateFindFieldFontDisplay()
            }
        }
    }

    private func updateFindFieldFontDisplay() {
        let description = FindFieldFont.displayDescription
        if findFieldFontValueLabel?.stringValue != description {
            findFieldFontValueLabel?.stringValue = description
        }
        findFieldFontResetButton?.isEnabled = FindFieldFont.isCustomized
    }

    @objc private func changeFindFieldFontClicked(_ sender: Any) {
        let fontManager = NSFontManager.shared
        fontManager.target = self
        fontManager.action = #selector(changeFindFieldFont(_:))
        fontManager.setSelectedFont(FindFieldFont.searchFont, isMultiple: false)
        fontManager.orderFrontFontPanel(self)
    }

    /// フォントパネルでフォントが選ばれた時
    @objc func changeFindFieldFont(_ sender: Any?) {
        guard let fontManager = sender as? NSFontManager else { return }
        FindFieldFont.setCustomFont(fontManager.convert(FindFieldFont.searchFont))
        updateFindFieldFontDisplay()
    }

    @objc private func resetFindFieldFontClicked(_ sender: Any) {
        FindFieldFont.reset()
        updateFindFieldFontDisplay()
        // フォントパネルが開いたままなら、選択中のフォントも標準に合わせる
        let fontManager = NSFontManager.shared
        if fontManager.target === self {
            fontManager.setSelectedFont(FindFieldFont.searchFont, isMultiple: false)
        }
    }

    // MARK: - Revert to Defaults Actions

    @IBAction func revertEditToDefaults(_ sender: Any) {
        // Reset all Edit tab settings to defaults
        defaults.set(false, forKey: UserDefaults.Keys.checkSpellingAsYouType)
        defaults.set(false, forKey: UserDefaults.Keys.checkGrammarWithSpelling)
        defaults.set(false, forKey: UserDefaults.Keys.dataDetectors)
        defaults.set(false, forKey: UserDefaults.Keys.smartLinks)
        defaults.set(false, forKey: UserDefaults.Keys.smartSeparationEnglishJapanese)
        defaults.set(false, forKey: UserDefaults.Keys.smartCopyPaste)
        defaults.set(true, forKey: UserDefaults.Keys.richTextSubstitutionsEnabled)
        defaults.set(false, forKey: UserDefaults.Keys.textReplacements)
        defaults.set(false, forKey: UserDefaults.Keys.smartQuotes)
        defaults.set(false, forKey: UserDefaults.Keys.smartDashes)
        defaults.set(false, forKey: UserDefaults.Keys.correctSpellingAutomatically)

        // Update UI
        checkSpellingAsYouTypeCheckBox?.state = .off
        checkGrammarWithSpellingCheckBox?.state = .off
        dataDetectorsCheckBox?.state = .off
        smartLinksCheckBox?.state = .off
        smartSeparationCheckBox?.state = .off
        smartCopyPasteCheckBox?.state = .off
        richTextSubstitutionsCheckBox?.state = .on
        textReplacementsCheckBox?.state = .off
        smartQuotesCheckBox?.state = .off
        smartDashesCheckBox?.state = .off
        correctSpellingAutomaticallyCheckBox?.state = .off

        applyTextEditingSettingsToAllWindows()
    }

    @IBAction func revertViewToDefaults(_ sender: Any) {
        // Reset all View tab settings to defaults
        defaults.set(0, forKey: UserDefaults.Keys.appearanceOption)
        defaults.set(false, forKey: UserDefaults.Keys.richTextAlwaysUsesLightMode)
        defaults.set(0, forKey: UserDefaults.Keys.dateFormatType)
        defaults.set(0, forKey: UserDefaults.Keys.timeFormatType)
        defaults.set("yyyy-MM-dd", forKey: UserDefaults.Keys.customDateFormat)
        defaults.set("HH:mm:ss", forKey: UserDefaults.Keys.customTimeFormat)
        defaults.set(0.0, forKey: UserDefaults.Keys.marginForDocumentEnd)

        // Update UI
        appearancePopupButton?.selectItem(withTag: 0)
        richTextAlwaysUsesLightModeCheckBox?.state = .off
        dateFormatPopupButton?.selectItem(withTag: 0)
        timeFormatPopupButton?.selectItem(withTag: 0)
        updateDateFormatDisplay()
        updateTimeFormatDisplay()
        endMarginPopupButton?.selectItem(withTag: 0)
        NotificationCenter.default.post(name: .endMarginPreferenceDidChange, object: nil)

        // Apply appearance change
        AppDelegate.applyAppearance(0)

        // Notify rich text light mode change
        NotificationCenter.default.post(
            name: NSNotification.Name("RichTextLightModeSettingChanged"),
            object: nil
        )
    }

    // MARK: - Export / Import / Revert All Settings

    // 書き出した設定ファイルに入れる目印と書き出し元の情報 (アプリ、バージョン、OS、日時) は
    // SettingsFileOrigin が受け持つ。Jedit iOS と共通。

    /// 読み込んだ設定値を検証する。
    /// 想定した型・値でなければ nil を返し、その項目は読み込まない。
    /// - Returns: 実際に書き込む値 (無効なエンコーディングは「自動」に倒す)
    private static func sanitizedValue(_ value: Any, forKey key: String) -> Any? {
        switch key {
        case UserDefaults.Keys.plainTextEncodingForRead,
             UserDefaults.Keys.plainTextEncodingForWrite,
             UserDefaults.Keys.defaultEncoding:
            guard let number = value as? NSNumber else { return nil }
            let rawValue = number.int64Value
            // 0 以下は「自動」。実在しないエンコーディングも「自動」に倒す。
            guard rawValue > 0 else { return 0 }
            let encoding = String.Encoding(rawValue: UInt(rawValue))
            return EncodingManager.isValidEncoding(encoding) ? Int(rawValue) : 0

        case UserDefaults.Keys.enabledEncodings, "Encodings":
            guard let numbers = value as? [NSNumber] else { return nil }
            let valid = numbers.filter {
                EncodingManager.isValidEncoding(String.Encoding(rawValue: $0.uintValue))
            }
            return valid.isEmpty ? nil : valid

        case "documentPresets":
            // JSON エンコードされたプリセット配列。壊れていれば読み込まない。
            guard let data = value as? Data,
                  (try? JSONSerialization.jsonObject(with: data)) is [Any] else { return nil }
            return data

        default:
            return value
        }
    }

    /// すべてのアプリ設定キーの一覧
    private static var allSettingsKeys: [String] {
        return [
            // 一般設定
            UserDefaults.Keys.autoStartOption,
            UserDefaults.Keys.startupOption,
            UserDefaults.Keys.appearanceOption,
            UserDefaults.Keys.richTextAlwaysUsesLightMode,
            UserDefaults.Keys.scaleMenuArray,
            UserDefaults.Keys.infoFieldRow,
            UserDefaults.Keys.dateFormatType,
            UserDefaults.Keys.timeFormatType,
            UserDefaults.Keys.customDateFormat,
            UserDefaults.Keys.customTimeFormat,
            // テキスト編集
            UserDefaults.Keys.checkSpellingAsYouType,
            UserDefaults.Keys.checkGrammarWithSpelling,
            UserDefaults.Keys.dataDetectors,
            UserDefaults.Keys.smartLinks,
            UserDefaults.Keys.smartSeparationEnglishJapanese,
            UserDefaults.Keys.smartCopyPaste,
            UserDefaults.Keys.dontShowContextMenuDefaultItems,
            UserDefaults.Keys.richTextSubstitutionsEnabled,
            UserDefaults.Keys.textReplacements,
            UserDefaults.Keys.smartQuotes,
            UserDefaults.Keys.smartDashes,
            UserDefaults.Keys.correctSpellingAutomatically,
            // エンコーディング
            UserDefaults.Keys.enabledEncodings,
            UserDefaults.Keys.defaultEncoding,
            UserDefaults.Keys.plainTextEncodingForRead,
            UserDefaults.Keys.plainTextEncodingForWrite,
            UserDefaults.Keys.plainTextLineEndingForWrite,
            UserDefaults.Keys.plainTextBomForWrite,
            UserDefaults.Keys.convertYenToBackSlash,
            UserDefaults.Keys.convertOverlineToTilde,
            UserDefaults.Keys.convertFullWidthTilde,
            "Encodings",  // EncodingManager のエンコーディングリスト
            // Markdown
            UserDefaults.Keys.openMarkdownAsPlainText,
            // Save As / 自動保存
            UserDefaults.Keys.useSaveAs,
            UserDefaults.Keys.disableAutosaveWhileTyping,
            // Line Cursor
            UserDefaults.Keys.lineCursorEnabled,
            UserDefaults.Keys.lineCursorColor,
            // 禁則処理
            UserDefaults.Keys.cantBeTopChars,
            UserDefaults.Keys.cantBeEndChars,
            UserDefaults.Keys.burasagariChars,
            UserDefaults.Keys.cantSeparateChars,
            // コンテキストメニュー
            UserDefaults.Keys.hiddenContextMenuActions,
            // 検索バー
            UserDefaults.Keys.findSearchHistory,
            UserDefaults.Keys.findReplaceHistory,
            UserDefaults.Keys.findRecentSearchEntries,
            UserDefaults.Keys.findRecentReplaceEntries,
            UserDefaults.Keys.findSavedPatterns,
            UserDefaults.Keys.findCaseSensitive,
            UserDefaults.Keys.findUseRegex,
            UserDefaults.Keys.findWholeWord,
            UserDefaults.Keys.findWrapAround,
            UserDefaults.Keys.findFieldFontName,
            UserDefaults.Keys.findFieldFontSize,
            // 新規書類プリセット (DocumentPresetManager)
            "documentPresets",
            "selectedDocumentPresetID",
            // テーマカラー (JOThemeColorPopupButton)
            "userThemeArray",
            // 書類情報パネル
            "DocumentInfoCountHalfAs05",
            // 青空文庫形式のルビを有効にする (Jedit Pro の設定。キーは AozoraRubyParser と同じ。Jedit では使わない)
            "JeditPro.ParseAozoraRuby",
        ]
    }

    @IBAction func exportAllSettings(_ sender: Any) {
        let savePanel = NSSavePanel()
        savePanel.title = NSLocalizedString("Export All Settings", comment: "")
        savePanel.nameFieldStringValue = "JeditSettings.plist"
        savePanel.allowedContentTypes = [.propertyList]

        guard let window = self.view.window else { return }
        savePanel.beginSheetModal(for: window) { response in
            guard response == .OK, let url = savePanel.url else { return }

            var dict = [String: Any]()
            for key in Self.allSettingsKeys {
                if let value = self.defaults.object(forKey: key) {
                    dict[key] = value
                }
            }

            // スタイルは UserDefaults ではなくファイルにあるので、別に入れる。
            if let styles = StyleManager.shared.settingsFileValue {
                dict[StyleManager.settingsFileKey] = styles
            }

            // Jedit が書き出した設定ファイルであることの目印と、書き出し元の情報
            // (アプリ、バージョン、OS、日時)。読み込み時に他アプリの設定ファイルを弾き、
            // 書き出し元を利用者に知らせるために使う。
            dict.merge(SettingsFileOrigin(bundle: .main).dictionary) { _, origin in origin }

            let plistData = NSDictionary(dictionary: dict)
            plistData.write(to: url, atomically: true)
        }
    }

    @IBAction func importAllSettings(_ sender: Any) {
        let openPanel = NSOpenPanel()
        openPanel.title = NSLocalizedString("Import All Settings", comment: "")
        openPanel.allowedContentTypes = [.propertyList]
        openPanel.allowsMultipleSelection = false

        guard let window = self.view.window else { return }
        openPanel.beginSheetModal(for: window) { response in
            guard response == .OK, let url = openPanel.url else { return }
            guard let dict = NSDictionary(contentsOf: url) as? [String: Any] else {
                let alert = NSAlert()
                alert.messageText = NSLocalizedString("Import Failed", comment: "")
                alert.informativeText = NSLocalizedString("The selected file is not a valid settings file.", comment: "")
                alert.alertStyle = .warning
                alert.addButton(withTitle: NSLocalizedString("OK", comment: ""))
                alert.beginSheetModal(for: window, completionHandler: nil)
                return
            }

            // Jedit が書き出した設定ファイルかどうかを確かめる。
            // 目印があれば確実。無い場合 (目印を書き出していなかった頃のファイル) は、
            // 未知のキーが 1 つも含まれないことをもって Jedit の設定ファイルとみなす。
            //
            // キー名の一致だけで受け入れてはいけない。JeditΩ の設定ファイルは
            // JOPlainTextEncoding など一部のキー名が Jedit と共通で、しかも値の意味が
            // 異なる (Ω は「自動」を 0xFFFFFFFF で持つ)。実際に Ω の設定ファイルを
            // 読み込ませて設定が壊れた報告がある。
            let knownKeys = Set(Self.allSettingsKeys)
            let hasMarker = dict[SettingsFileOrigin.formatKey] != nil
            let unknownKeys = dict.keys.filter {
                !knownKeys.contains($0) && !SettingsFileOrigin.infoKeys.contains($0)
                    && $0 != StyleManager.settingsFileKey
            }

            if !hasMarker && !unknownKeys.isEmpty {
                let alert = NSAlert()
                alert.messageText = NSLocalizedString("Import Failed", comment: "")
                alert.informativeText = NSLocalizedString("This file was not exported by Jedit. Settings files from other applications, including JeditΩ, cannot be imported.", comment: "")
                alert.alertStyle = .warning
                alert.addButton(withTitle: NSLocalizedString("OK", comment: ""))
                alert.beginSheetModal(for: window, completionHandler: nil)
                return
            }

            // 既知のキーだけを取り出し、値も検証する。
            var settingsToApply = [String: Any]()
            for key in Self.allSettingsKeys {
                guard let value = dict[key],
                      let sanitized = Self.sanitizedValue(value, forKey: key) else { continue }
                settingsToApply[key] = sanitized
            }

            // スタイル。入っていない (以前の Jedit で書き出した) か、壊れていれば nil で、今のスタイルを残す。
            let importedStyles = StyleManager.styles(
                fromSettingsFileValue: dict[StyleManager.settingsFileKey])

            if settingsToApply.isEmpty && importedStyles == nil {
                let alert = NSAlert()
                alert.messageText = NSLocalizedString("Import Failed", comment: "")
                alert.informativeText = NSLocalizedString("This file does not contain any Jedit settings.", comment: "")
                alert.alertStyle = .warning
                alert.addButton(withTitle: NSLocalizedString("OK", comment: ""))
                alert.beginSheetModal(for: window, completionHandler: nil)
                return
            }

            // 確認アラートを表示。書き出し元 (アプリ、バージョン、OS、日時) と、
            // 別のアプリや新しいバージョンで書き出したものなら、その旨も知らせる。
            let origin = SettingsFileOrigin(dictionary: dict)
            let current = SettingsFileOrigin(bundle: .main)
            let paragraphs = origin.confirmationParagraphs(comparedTo: current)
                + [NSLocalizedString("Current settings will be overwritten. Jedit will quit after importing. Do you want to continue?", comment: "")]
            let confirm = NSAlert()
            confirm.messageText = NSLocalizedString("Import All Settings", comment: "")
            confirm.informativeText = paragraphs.joined(separator: "\n\n")
            confirm.alertStyle = .warning
            confirm.addButton(withTitle: NSLocalizedString("Continue", comment: ""))
            confirm.addButton(withTitle: NSLocalizedString("Cancel", comment: ""))
            confirm.beginSheetModal(for: window) { confirmResponse in
                guard confirmResponse == .alertFirstButtonReturn else { return }

                // 失敗することのあるスタイルの書き込みを先に済ませる。書けなければ、ほかの設定も変えない。
                if let importedStyles {
                    do {
                        try StyleManager.shared.replaceStyles(with: importedStyles)
                    } catch {
                        confirm.window.orderOut(nil)
                        let alert = NSAlert()
                        alert.messageText = NSLocalizedString("Import Failed", comment: "")
                        alert.informativeText = error.localizedDescription
                        alert.alertStyle = .warning
                        alert.addButton(withTitle: NSLocalizedString("OK", comment: ""))
                        alert.beginSheetModal(for: window, completionHandler: nil)
                        return
                    }
                }

                for (key, value) in settingsToApply {
                    self.defaults.set(value, forKey: key)
                }

                // インポートした設定を確実にディスクに書き込む
                self.defaults.synchronize()

                // メモリ上のキャッシュと競合するため、アプリを終了する
                NSApplication.shared.terminate(nil)
            }
        }
    }

    @IBAction func revertAllSettingsToFactory(_ sender: Any) {
        guard let window = self.view.window else { return }

        let alert = NSAlert()
        alert.messageText = NSLocalizedString("Revert All Settings to Factory Settings", comment: "")
        alert.informativeText = NSLocalizedString("All settings will be reset to their default values. Jedit will quit after resetting. This cannot be undone.", comment: "")
        alert.alertStyle = .critical
        alert.addButton(withTitle: NSLocalizedString("Revert", comment: ""))
        alert.addButton(withTitle: NSLocalizedString("Cancel", comment: ""))

        alert.beginSheetModal(for: window) { response in
            guard response == .alertFirstButtonReturn else { return }

            // すべての設定キーを削除
            for key in Self.allSettingsKeys {
                self.defaults.removeObject(forKey: key)
            }

            // デフォルト値を再登録
            UserDefaults.registerDefaults()

            // ログインアイテムの登録を解除
            do {
                try SMAppService.mainApp.unregister()
            } catch {
                // エラーは無視 - 登録されていない可能性がある
            }

            // 設定を確実にディスクに書き込む
            self.defaults.synchronize()

            // メモリ上のキャッシュと競合するため、アプリを終了する
            NSApplication.shared.terminate(nil)
        }
    }

    // MARK: - Apply Text Editing Settings

    /// すべてのウィンドウのテキストビューに設定を適用
    private func applyTextEditingSettingsToAllWindows() {
        NotificationCenter.default.post(name: .textEditingPreferencesDidChange, object: nil)
    }
}

// MARK: - Notification Name Extension

extension Notification.Name {
    static let textEditingPreferencesDidChange = Notification.Name("textEditingPreferencesDidChange")

    /// 一般設定 > 表示 の「文末の余白」が変わったときに送信される。
    /// 開いている書類のテキストビューに新しい余白を反映させるために使う。
    static let endMarginPreferenceDidChange = Notification.Name("endMarginPreferenceDidChange")
}
