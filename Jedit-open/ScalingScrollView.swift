//
//  ScalingScrollView.swift
//  Jedit-open
//
//  Created by 松本慧 on 2026/01/01.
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


class ScalingScrollView: NSScrollView {

    // MARK: - Notifications

    static let magnificationDidChangeNotification = Notification.Name("ScalingScrollViewMagnificationDidChange")

    // MARK: - Properties

    private var currentMagnification: CGFloat = 1.0
    private var frameObserver: Any?

    /// フレーム変更時にコンテナサイズを自動調整するかどうか
    /// trueの場合: follows window widthモード（ウィンドウ幅に追従）
    /// falseの場合: follows paper width / fixed width / no wrapモード（EditorWindowControllerが管理）
    var autoAdjustsContainerSizeOnFrameChange: Bool = true

    // MARK: - Split Buttons

    private var splitNoneButton: NSButton?
    private var splitVertButton: NSButton?
    private var splitHoriButton: NSButton?

    /// スプリットボタンのアクションターゲット（通常はEditorWindowController）
    weak var splitButtonTarget: AnyObject?

    // MARK: - Edit Lock Button

    /// 編集ロックボタン（水平スクロールバーの左端、テキストタイプボタンの左に配置）
    private var editLockButton: NSButton?

    // MARK: - Text Type Button

    /// テキストタイプボタン（水平スクロールバーの左端に配置）
    private var textTypeButton: NSButton?

    // MARK: - Scale Button

    /// スケール表示＆メニューボタン（水平スクロールバーのテキストタイプボタンの右に配置）
    private var scaleButton: NSButton?
    private var scaleMenu: ScaleMenu?

    // MARK: - Info Field

    /// 情報フィールド（スケールボタンの右に配置、クリックで行を切り替え）
    private var infoField: NSButton?

    /// 書類情報パネル表示ボタン（情報フィールドの右に配置）
    private var infoPanelButton: NSButton?

    /// 情報フィールドの行名（Location[Size] タブと同じ）
    private static let infoRowNames = [
        "Location",
        "Characters",
        "Visible Chars",
        "Words",
        "Rows",
        "Paragraphs",
        "Pages",
        "Char. Code"
    ]

    /// 現在表示中の行インデックス
    private var infoFieldRow: Int {
        get { UserDefaults.standard.integer(forKey: UserDefaults.Keys.infoFieldRow) }
        set { UserDefaults.standard.set(newValue, forKey: UserDefaults.Keys.infoFieldRow) }
    }

    /// 現在の統計情報（EditorWindowController から更新される）
    private var currentStatistics: DocumentStatistics?

    // MARK: - Initialization

    override func awakeFromNib() {
        super.awakeFromNib()
        // 書類ウィンドウのスクロールバーは常に表示する（自動非表示しない）。
        autohidesScrollers = false
        applyLegacyScrollerStyle()
        observePreferredScrollerStyleChange()
        setupMagnification()
        setupFrameObserver()
        setupSplitButtons()
        setupEditLockButton()
        setupTextTypeButton()
        setupScaleButton()
        setupInfoField()
        setupInfoPanelButton()
    }

    /// スクロールバーを常に表示する（legacy スタイル固定）。
    ///
    /// システム設定 > 外観 > 「スクロールバーの表示」が「内容のスクロール時のみ」/
    /// 「マウスまたはトラックパッドに基づいて自動的に」でも、書類ウィンドウでは常に
    /// スクロールバーとつまみを出したい。
    ///
    /// 以前は scrollerStyle の getter を .legacy 固定にし、setter を空にしていたが、
    /// これはつまみが描かれないバグになっていた。スクロールバーの実体である NSScroller
    /// は自分自身の scrollerStyle を持っており、AppKit はそれを
    /// -[NSScrollView setScrollerStyle:] 経由でスクローラーへ伝播させる。setter を
    /// 潰すとこの伝播経路ごと塞いでしまうため、システム既定が overlay の Mac では
    ///   - NSScrollView のレイアウトは legacy（溝の場所は確保される）
    ///   - NSScroller 本体は overlay のまま（静止時はつまみを描かない）
    /// という食い違いが起き、「スクロールバーの中につまみがない。ウィンドウを
    /// リサイズすると現れる」状態になっていた (2 名のユーザーから報告)。
    ///
    /// そこで setter は塞がず、実際に .legacy を書き込んでスクローラーまで届かせる。
    /// AppKit は環境設定の変更やマウス着脱でシステム既定に戻すので、
    /// preferredScrollerStyleDidChangeNotification で再適用する。
    private func applyLegacyScrollerStyle() {
        if scrollerStyle != .legacy {
            scrollerStyle = .legacy
        }
        // scrollerStyle の伝播はスクローラー生成前だと届かないので、個体にも明示する
        var scrollerChanged = false
        for scroller in [verticalScroller, horizontalScroller].compactMap({ $0 })
        where scroller.scrollerStyle != .legacy {
            scroller.scrollerStyle = .legacy
            scrollerChanged = true
        }
        // 個体の scrollerStyle を変えてもスクロールビューは tile し直さない。
        // overlay のまま tile された配置 (クリップビューがスクロールバーの下まで広がる) が
        // 残るので、ここで組み直す。
        if scrollerChanged {
            tile()
        }
    }

    private func observePreferredScrollerStyleChange() {
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handlePreferredScrollerStyleDidChange(_:)),
            name: NSScroller.preferredScrollerStyleDidChangeNotification,
            object: nil
        )
    }

    @objc private func handlePreferredScrollerStyleDidChange(_ notification: Notification) {
        // AppKit がシステム既定を反映し終えたあとに上書きしたいので次のパスに回す
        DispatchQueue.main.async { [weak self] in
            self?.applyLegacyScrollerStyle()
        }
    }

    /// ウィンドウに載った時点ではスクローラーが生成済みなので、そこでも念のため適用する
    /// (hasVerticalScroller などを awakeFromNib より後に設定する経路があるため)。
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard window != nil else { return }
        applyLegacyScrollerStyle()
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
        if let observer = frameObserver {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    // MARK: - Setup

    private func setupMagnification() {
        allowsMagnification = true
        minMagnification = 0.25
        maxMagnification = 4.0
        magnification = 1.0
        currentMagnification = 1.0
    }

    private func setupFrameObserver() {
        // フレーム変更通知を有効にする
        postsFrameChangedNotifications = true

        // フレーム変更時にテキストコンテナサイズを更新。
        // selector ベースで登録し、main queue への async dispatch を回避する
        // (block + queue: .main だと notification.object が self (NSScrollView) を
        // 強参照、scrollView は documentView (NSTextView) を強参照するため、
        // 書類クローズ後に block release が遅延し textView の遅延 dealloc を
        // 引き起こすクラッシュ経路の一因となる)。
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleFrameDidChange(_:)),
            name: NSView.frameDidChangeNotification,
            object: self
        )
    }

    @objc private func handleFrameDidChange(_ notification: Notification) {
        // ライブリサイズ中は更新しない
        guard !inLiveResize else { return }
        updateTextContainerSize()
    }

    private func setupSplitButtons() {
        // スプリットボタンのサイズ（画像サイズに合わせる: 16x12）
        let buttonWidth: CGFloat = 16.0
        let buttonHeight: CGFloat = 12.0

        // splitNoneButton - 単一ビューに戻す
        let noneButton = NSButton(frame: NSRect(x: 0, y: 0, width: buttonWidth, height: buttonHeight))
        noneButton.title = ""
        noneButton.setButtonType(.momentaryLight)
        noneButton.bezelStyle = .shadowlessSquare
        noneButton.isBordered = false
        noneButton.image = NSImage(named: "splitNone")
        noneButton.imagePosition = .imageOnly
        noneButton.imageScaling = .scaleNone
        noneButton.target = nil
        noneButton.action = #selector(EditorWindowController.collapseViews(_:))
        noneButton.refusesFirstResponder = true
        noneButton.toolTip = "Collapse to single view.".localized
        addSubview(noneButton)
        splitNoneButton = noneButton

        // splitHoriButton - 水平分割
        let horiButton = NSButton(frame: NSRect(x: 0, y: 0, width: buttonWidth, height: buttonHeight))
        horiButton.title = ""
        horiButton.setButtonType(.momentaryLight)
        horiButton.bezelStyle = .shadowlessSquare
        horiButton.isBordered = false
        horiButton.image = NSImage(named: "splitHori")
        horiButton.imagePosition = .imageOnly
        horiButton.imageScaling = .scaleNone
        horiButton.target = nil
        horiButton.action = #selector(EditorWindowController.splitHorizontally(_:))
        horiButton.refusesFirstResponder = true
        horiButton.toolTip = "Split view horizontally.".localized
        addSubview(horiButton)
        splitHoriButton = horiButton

        // splitVertButton - 垂直分割
        let vertButton = NSButton(frame: NSRect(x: 0, y: 0, width: buttonWidth, height: buttonHeight))
        vertButton.title = ""
        vertButton.setButtonType(.momentaryLight)
        vertButton.bezelStyle = .shadowlessSquare
        vertButton.isBordered = false
        vertButton.image = NSImage(named: "splitVert")
        vertButton.imagePosition = .imageOnly
        vertButton.imageScaling = .scaleNone
        vertButton.target = nil
        vertButton.action = #selector(EditorWindowController.splitVertically(_:))
        vertButton.refusesFirstResponder = true
        vertButton.toolTip = "Split view vertically.".localized
        addSubview(vertButton)
        splitVertButton = vertButton
    }

    private func setupEditLockButton() {
        // 編集ロックボタン（水平スクロールバーの左端に配置）
        let button = NSButton(frame: NSRect(x: 0, y: 0, width: 20, height: 15))
        button.title = ""
        button.setButtonType(.momentaryLight)
        button.bezelStyle = .smallSquare
        button.isBordered = true
        button.imagePosition = .imageOnly
        button.imageScaling = .scaleProportionallyDown
        // 初期状態: 編集可能 (pencil)
        if let image = NSImage(systemSymbolName: "pencil", accessibilityDescription: "Editable") {
            let config = NSImage.SymbolConfiguration(pointSize: 11, weight: .medium)
            button.image = image.withSymbolConfiguration(config)
        }
        button.target = nil
        button.action = #selector(EditorWindowController.togglePreventEditing(_:))
        button.refusesFirstResponder = true
        button.toolTip = "Toggle editing lock".localized
        addSubview(button)
        editLockButton = button
    }

    private func setupTextTypeButton() {
        // テキストタイプボタン（水平スクロールバーの左端に配置）
        let button = NSButton(frame: NSRect(x: 0, y: 0, width: 36, height: 15))
        button.title = "Plain"
        button.setButtonType(.momentaryLight)
        button.bezelStyle = .smallSquare
        button.isBordered = true
        button.font = NSFont.systemFont(ofSize: 10)
        button.target = nil
        button.action = #selector(EditorWindowController.toggleRichText(_:))
        button.refusesFirstResponder = true
        button.toolTip = "Document type".localized
        addSubview(button)
        textTypeButton = button
    }

    private func setupScaleButton() {
        // ScaleMenu を作成
        let menu = ScaleMenu(title: "Scale")
        menu.delegate = menu  // awakeFromNib が呼ばれないため明示的に設定
        menu.scaleMenuDelegate = self
        menu.setParentView(self)
        scaleMenu = menu

        // NSButton を作成（クリック時に ScaleMenu をポップアップ表示）
        let button = NSButton(frame: NSRect(x: 0, y: 0, width: 38, height: 15))
        button.title = "100%"
        button.setButtonType(.momentaryLight)
        button.bezelStyle = .smallSquare
        button.isBordered = true
        button.font = NSFont.systemFont(ofSize: 10)
        button.target = self
        button.action = #selector(scaleButtonClicked(_:))
        button.refusesFirstResponder = true
        button.toolTip = "Document scale".localized

        addSubview(button)
        scaleButton = button

        // 初期表示
        updateScaleDisplay()
    }

    @objc private func scaleButtonClicked(_ sender: NSButton) {
        guard let menu = scaleMenu else { return }
        // ボタンの左下からメニューをポップアップ表示
        let location = NSPoint(x: 0, y: sender.bounds.height)
        menu.popUp(positioning: nil, at: location, in: sender)
    }

    private func setupInfoField() {
        let button = NSButton(frame: NSRect(x: 0, y: 0, width: 150, height: 15))
        button.title = ""
        button.setButtonType(.momentaryLight)
        button.bezelStyle = .smallSquare
        button.isBordered = true
        button.font = NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .regular)
        button.alignment = .center
        button.target = self
        button.action = #selector(infoFieldClicked(_:))
        button.refusesFirstResponder = true
        button.toolTip = "Click to cycle through statistics".localized

        addSubview(button)
        infoField = button

        // 統計情報変更通知を監視
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(statisticsDidChange(_:)),
            name: Document.statisticsDidChangeNotification,
            object: nil
        )

        updateInfoField()
    }

    private func setupInfoPanelButton() {
        let size: CGFloat = 15
        let button = NSButton(frame: NSRect(x: 0, y: 0, width: size, height: size))
        button.title = ""
        button.setButtonType(.momentaryLight)
        button.bezelStyle = .smallSquare
        button.isBordered = true
        button.imagePosition = .imageOnly
        button.imageScaling = .scaleNone
        if let image = NSImage(systemSymbolName: "info", accessibilityDescription: "Document Info") {
            let config = NSImage.SymbolConfiguration(pointSize: 11, weight: .medium)
            button.image = image.withSymbolConfiguration(config)
        }
        button.target = nil
        button.action = #selector(AppDelegate.showDocumentInfo(_:))
        button.refusesFirstResponder = true
        button.toolTip = "Show Document Info".localized

        addSubview(button)
        infoPanelButton = button
    }

    @objc private func infoFieldClicked(_ sender: NSButton) {
        let totalRows = Self.infoRowNames.count
        infoFieldRow = (infoFieldRow + 1) % totalRows
        updateInfoField()
    }

    @objc private func statisticsDidChange(_ notification: Notification) {
        // 自分の所属する EditorWindowController の Document からの通知かチェック
        guard let document = notification.object as? Document,
              let windowController = window?.windowController as? EditorWindowController,
              let myDocument = windowController.document as? Document,
              document === myDocument else { return }
        currentStatistics = document.statistics
        updateInfoField()
    }

    /// 情報フィールドの表示を更新
    func updateInfoField() {
        guard let button = infoField else { return }
        let row = infoFieldRow
        let rowName = Self.infoRowNames[row].localized
        let stats = currentStatistics ?? DocumentStatistics()

        let selText = infoSelectionText(for: row, stats: stats)
        let wholeText = infoWholeText(for: row, stats: stats)

        if wholeText.isEmpty {
            button.title = "\(rowName): \(selText)"
        } else if selText.isEmpty {
            button.title = "\(rowName): \(wholeText)"
        } else {
            button.title = "\(rowName): \(selText) / \(wholeText)"
        }
    }

    /// Selection 列の情報テキスト
    private func infoSelectionText(for row: Int, stats: DocumentStatistics) -> String {
        let f: (Int) -> String = DocumentStatistics.formatted
        let fd: (Double) -> String = DocumentStatistics.formatted
        let hasSelection = (stats.selectionLength > 0)

        switch row {
        case 0: // Location
            if stats.totalCharacters > 0 {
                let percent = Int(round(Double(stats.selectionLocation) / Double(stats.totalCharacters) * 100))
                return "\(percent) %"
            }
            return "0 %"

        case 1: // Characters
            if hasSelection {
                return "\(f(stats.selectionLocation)) [\(f(stats.selectionCharacters))]"
            }
            return f(stats.selectionLocation)

        case 2: // Visible Chars
            if hasSelection {
                return "[\(fd(stats.selectionVisibleChars))]"
            }
            return ""

        case 3: // Words
            if hasSelection {
                return "\(f(stats.locationWords)) [\(f(stats.selectionWords))]"
            }
            return f(stats.locationWords)

        case 4: // Rows
            if !stats.showRows { return "–" }
            if hasSelection {
                return "\(f(stats.locationRows)) [\(f(stats.selectionRows))]"
            }
            return f(stats.locationRows)

        case 5: // Paragraphs
            if hasSelection {
                return "\(f(stats.locationParagraphs)) [\(f(stats.selectionParagraphs))]"
            }
            return f(stats.locationParagraphs)

        case 6: // Pages
            if !stats.showPages { return "–" }
            if hasSelection {
                return "\(f(stats.locationPages)) [\(f(stats.selectionPages))]"
            }
            return f(stats.locationPages)

        case 7: // Char. Code
            return stats.charCode

        default:
            return ""
        }
    }

    /// Whole Doc. 列の情報テキスト
    private func infoWholeText(for row: Int, stats: DocumentStatistics) -> String {
        let f: (Int) -> String = DocumentStatistics.formatted
        let fd: (Double) -> String = DocumentStatistics.formatted

        switch row {
        case 0: // Location
            return "100 %"
        case 1: // Characters
            return f(stats.totalCharacters)
        case 2: // Visible Chars
            return fd(stats.totalVisibleChars)
        case 3: // Words
            return f(stats.totalWords)
        case 4: // Rows
            if !stats.showRows { return "–" }
            return f(stats.totalRows)
        case 5: // Paragraphs
            return f(stats.totalParagraphs)
        case 6: // Pages
            if !stats.showPages { return "–" }
            return f(stats.totalPages)
        case 7: // Char. Code
            return ""
        default:
            return ""
        }
    }

    /// テキストタイプボタンのタイトルを更新
    /// - Parameter typeName: 表示するタイプ名（"Plain", "Rich", "MD", "DOC", "DOCX", "ODT" など）
    func updateTextTypeButton(typeName: String) {
        textTypeButton?.title = typeName
    }

    /// スケール表示を現在の倍率で更新
    func updateScaleDisplay() {
        let percent = Int(round(currentMagnification * 100))
        scaleButton?.title = "\(percent)%"
    }

    /// 編集ロックボタンの表示を更新
    /// - Parameter isEditable: trueの場合は"pencil"（編集可能）、falseの場合は"pencil.slash"（ロック）を表示
    func updateEditLockButton(isEditable: Bool) {
        guard let button = editLockButton else { return }
        let symbolName = isEditable ? "pencil" : "pencil.slash"
        let description = isEditable ? "Editable" : "Read Only"
        if let image = NSImage(systemSymbolName: symbolName, accessibilityDescription: description) {
            let config = NSImage.SymbolConfiguration(pointSize: 11, weight: .medium)
            button.image = image.withSymbolConfiguration(config)
        }
        button.toolTip = isEditable
            ? "Prevent Editing".localized
            : "Allow Editing".localized
    }

    // MARK: - Live Resize

    override func viewDidEndLiveResize() {
        super.viewDidEndLiveResize()
        // リサイズ完了後にコンテナサイズを再計算
        updateTextContainerSize()
    }

    // MARK: - Tile Override

    /// クリップビュー (本文の表示領域) がスクロールバーの下に潜り込んでいたら、重なる分を削る。
    ///
    /// 行番号表示 (スクロールビューを Auto Layout 配下に置く) のとき、legacy スタイルの
    /// スクロールバーでもクリップビューがスクロールバーの下まで広がり、AppKit は重なりを
    /// クリップビューの自動インセット (右 17・下 17) で逃がしていた (macOS 26/27 で実測:
    /// スクロールビュー幅 791 = クリップ幅 791)。Jedit は本文の幅をクリップビューの外寸で
    /// 決めているので、本文の右端が縦スクロールバーに隠れ、隠れた分だけ横スクロールが
    /// 生じていた。下端も横スクロールバー (ステータス表示) の裏に本文が透けていた。
    /// 重なりが無ければ何もしない。
    ///
    /// 判定はスクローラー個体ではなくスクロールビューの scrollerStyle で行う。書類を開いた
    /// 直後の tile の時点で個体がまだ overlay のままだと、個体で判定すると素通りしてしまう
    /// (macOS 27 でリサイズするまで本文がはみ出す報告。見立てでありログ未確認)。
    private func excludeScrollersFromContentView() {
        guard scrollerStyle == .legacy else { return }
        var clipFrame = contentView.frame
        let original = clipFrame

        if hasVerticalScroller, let scroller = verticalScroller, !scroller.isHidden,
           clipFrame.intersects(scroller.frame) {
            if scroller.frame.midX >= clipFrame.midX {
                clipFrame.size.width = scroller.frame.minX - clipFrame.minX
            } else {
                clipFrame.size.width = clipFrame.maxX - scroller.frame.maxX
                clipFrame.origin.x = scroller.frame.maxX
            }
        }
        if hasHorizontalScroller, let scroller = horizontalScroller, !scroller.isHidden,
           clipFrame.intersects(scroller.frame) {
            if scroller.frame.midY >= clipFrame.midY {
                clipFrame.size.height = scroller.frame.minY - clipFrame.minY
            } else {
                clipFrame.size.height = clipFrame.maxY - scroller.frame.maxY
                clipFrame.origin.y = scroller.frame.maxY
            }
        }

        guard clipFrame != original, clipFrame.width > 0, clipFrame.height > 0 else { return }
        contentView.frame = clipFrame

        // 重なりを逃がしていた自動インセットが削ったあとも残ると余白が二重になるので、
        // 削った側は 0 に戻す。
        var insets = contentView.contentInsets
        if clipFrame.width != original.width { insets.right = 0 }
        if clipFrame.height != original.height { insets.bottom = 0 }
        if insets.right != contentView.contentInsets.right
            || insets.bottom != contentView.contentInsets.bottom {
            contentView.contentInsets = insets
        }
    }

    override func tile() {
        super.tile()
        // スプリットボタン等でスクローラーの frame を詰めたあとに判定したいので最後に行う
        defer { excludeScrollersFromContentView() }

        guard let verticalScroller = verticalScroller,
              let splitNoneButton = splitNoneButton,
              let splitHoriButton = splitHoriButton,
              let splitVertButton = splitVertButton else {
            return
        }

        var verticalScrollerFrame = verticalScroller.frame
        let buttonHeight = splitNoneButton.frame.height

        // splitNoneButton - 縦スクロールバーの最上部
        var buttonFrame = verticalScrollerFrame
        buttonFrame.size.height = buttonHeight
        buttonFrame.size.width = verticalScrollerFrame.width

        verticalScrollerFrame.origin.y += buttonHeight
        verticalScrollerFrame.size.height -= buttonHeight
        verticalScroller.frame = verticalScrollerFrame
        splitNoneButton.frame = buttonFrame

        // splitHoriButton - splitNoneButtonの下
        buttonFrame = verticalScrollerFrame
        buttonFrame.size.height = buttonHeight
        buttonFrame.size.width = verticalScrollerFrame.width

        verticalScrollerFrame.origin.y += buttonHeight
        verticalScrollerFrame.size.height -= buttonHeight
        verticalScroller.frame = verticalScrollerFrame
        splitHoriButton.frame = buttonFrame

        // splitVertButton - splitHoriButtonの下
        buttonFrame = verticalScrollerFrame
        buttonFrame.size.height = buttonHeight
        buttonFrame.size.width = verticalScrollerFrame.width

        verticalScrollerFrame.origin.y += buttonHeight
        verticalScrollerFrame.size.height -= buttonHeight
        verticalScroller.frame = verticalScrollerFrame
        splitVertButton.frame = buttonFrame

        // 編集ロックボタンとテキストタイプボタン - 水平スクロールバーの左端に配置
        if let horizontalScroller = horizontalScroller {
            var horizontalScrollerFrame = horizontalScroller.frame

            // 編集ロックボタン - 最左端
            if let editLockButton = editLockButton {
                let editLockButtonWidth = editLockButton.frame.width

                var editLockButtonFrame = horizontalScrollerFrame
                editLockButtonFrame.size.width = editLockButtonWidth
                editLockButtonFrame.size.height = horizontalScrollerFrame.height
                editLockButton.frame = editLockButtonFrame

                horizontalScrollerFrame.origin.x += editLockButtonWidth
                horizontalScrollerFrame.size.width -= editLockButtonWidth
            }

            // テキストタイプボタン - 編集ロックボタンの右
            if let textTypeButton = textTypeButton {
                let textTypeButtonWidth = textTypeButton.frame.width

                var textTypeButtonFrame = horizontalScrollerFrame
                textTypeButtonFrame.size.width = textTypeButtonWidth
                textTypeButtonFrame.size.height = horizontalScrollerFrame.height
                textTypeButton.frame = textTypeButtonFrame

                horizontalScrollerFrame.origin.x += textTypeButtonWidth
                horizontalScrollerFrame.size.width -= textTypeButtonWidth
            }

            // スケールボタン - テキストタイプボタンの右
            if let scaleButton = scaleButton {
                let scaleButtonWidth = scaleButton.frame.width

                var scaleButtonFrame = horizontalScrollerFrame
                scaleButtonFrame.size.width = scaleButtonWidth
                scaleButtonFrame.size.height = horizontalScrollerFrame.height
                scaleButton.frame = scaleButtonFrame

                horizontalScrollerFrame.origin.x += scaleButtonWidth
                horizontalScrollerFrame.size.width -= scaleButtonWidth
            }

            // 情報フィールド - スケールボタンの右
            if let infoField = infoField {
                let infoFieldWidth = infoField.frame.width

                var infoFieldFrame = horizontalScrollerFrame
                infoFieldFrame.size.width = infoFieldWidth
                infoFieldFrame.size.height = horizontalScrollerFrame.height
                infoField.frame = infoFieldFrame

                horizontalScrollerFrame.origin.x += infoFieldWidth
                horizontalScrollerFrame.size.width -= infoFieldWidth
            }

            // 書類情報パネルボタン - 情報フィールドの右
            if let infoPanelButton = infoPanelButton {
                let buttonWidth = infoPanelButton.frame.width

                var buttonFrame = horizontalScrollerFrame
                buttonFrame.size.width = buttonWidth
                buttonFrame.size.height = horizontalScrollerFrame.height
                infoPanelButton.frame = buttonFrame

                horizontalScrollerFrame.origin.x += buttonWidth
                horizontalScrollerFrame.size.width -= buttonWidth
            }

            // 水平スクロールバーのフレームを更新
            horizontalScroller.frame = horizontalScrollerFrame
        }
    }

    // MARK: - Appearance Change

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        // アピアランス変更時にスプリットボタンの画像を再設定
        updateSplitButtonImages()
    }

    private func updateSplitButtonImages() {
        // NSImageはアセットカタログのダークモード対応画像を自動で取得するが、
        // 既存のボタンの画像は更新されないため、明示的に再設定する
        splitNoneButton?.image = NSImage(named: "splitNone")
        splitHoriButton?.image = NSImage(named: "splitHori")
        splitVertButton?.image = NSImage(named: "splitVert")
    }

    // MARK: - Zoom Methods

    func zoomIn() {
        let newMagnification = min(currentMagnification * 1.2, maxMagnification)
        setMagnification(newMagnification, centeredAt: NSPoint(x: bounds.midX, y: bounds.midY))
        currentMagnification = newMagnification
        updateTextContainerSize()
        updateScaleDisplay()
        postMagnificationNotification()
    }

    func zoomOut() {
        let newMagnification = max(currentMagnification / 1.2, minMagnification)
        setMagnification(newMagnification, centeredAt: NSPoint(x: bounds.midX, y: bounds.midY))
        currentMagnification = newMagnification
        updateTextContainerSize()
        updateScaleDisplay()
        postMagnificationNotification()
    }

    func resetZoom() {
        setMagnification(1.0, centeredAt: NSPoint(x: bounds.midX, y: bounds.midY))
        currentMagnification = 1.0
        updateTextContainerSize()
        updateScaleDisplay()
        postMagnificationNotification()
    }

    func setZoomLevel(_ level: CGFloat) {
        let clampedLevel = max(minMagnification, min(level, maxMagnification))
        setMagnification(clampedLevel, centeredAt: NSPoint(x: bounds.midX, y: bounds.midY))
        currentMagnification = clampedLevel
        updateTextContainerSize()
        updateScaleDisplay()
        postMagnificationNotification()
    }

    private func postMagnificationNotification() {
        NotificationCenter.default.post(
            name: ScalingScrollView.magnificationDidChangeNotification,
            object: self,
            userInfo: ["magnification": currentMagnification]
        )
    }

    // MARK: - Scroll Wheel (Vertical Layout)

    /// scrollWheel(with:) をオーバーライドすると、AppKit はトラックパッドの
    /// レスポンシブスクロールを無効にする。ジェスチャーには手を加えないので、互換と明示する。
    override class var isCompatibleWithResponsiveScrolling: Bool { true }

    /// 縦書きでは文章が右から左へ進むので、マウスホイールの縦回転を横スクロールに変える。
    /// 手前に回す (横書きなら下へ進む) と左へ、つまり文章の先へ進む。
    /// shift を押しながら回したときは、逆に縦スクロールにする。
    override func scrollWheel(with event: NSEvent) {
        super.scrollWheel(with: verticalLayoutWheelEvent(from: event) ?? event)
    }

    /// 書類が縦書きで表示されているか（連続表示・ページ表示の両方）
    private var isShowingVerticalLayout: Bool {
        if let pageView = documentView as? MultiplePageView {
            return pageView.isVerticalLayout
        }
        return (documentView as? NSTextView)?.layoutOrientation == .vertical
    }

    /// 縦書き用に縦横を入れ替えたホイールイベントを返す。入れ替えの対象でなければ nil。
    private func verticalLayoutWheelEvent(from event: NSEvent) -> NSEvent? {
        // トラックパッドや Magic Mouse は phase を持ち、もともと縦横に自由に動かせるので対象外
        guard event.phase.isEmpty, event.momentumPhase.isEmpty,
              isShowingVerticalLayout,
              let documentView = documentView,
              documentView.frame.width > contentView.bounds.width + 0.5 else { return nil }

        // shift + 縦回転は、システムが横方向のイベントに変えて届ける。
        // shift なしの横方向は横ホイールの操作なので、そのまま横スクロールさせる。
        let isShifted = event.modifierFlags.contains(.shift)
        let deltaX = event.scrollingDeltaX
        let deltaY = event.scrollingDeltaY
        let turnsToHorizontal = !isShifted && deltaX == 0 && deltaY != 0
        let turnsToVertical = isShifted && deltaX != 0 && deltaY == 0
        guard turnsToHorizontal || turnsToVertical,
              let cgEvent = event.cgEvent?.copy() else { return nil }

        // (行単位, 固定小数点, ピクセル単位) の移動量。行単位を書き込むと残りの 2 つも
        // 書き換えられるので、必ずこの順に設定する。
        let axis1: [CGEventField] = [.scrollWheelEventDeltaAxis1,
                                     .scrollWheelEventFixedPtDeltaAxis1,
                                     .scrollWheelEventPointDeltaAxis1]
        let axis2: [CGEventField] = [.scrollWheelEventDeltaAxis2,
                                     .scrollWheelEventFixedPtDeltaAxis2,
                                     .scrollWheelEventPointDeltaAxis2]
        // どちらの軸に入っているかは shift の扱いしだいなので、値のあるほうを使う
        let deltas = zip(axis1, axis2).map { field1, field2 -> Double in
            let value = cgEvent.getDoubleValueField(field1)
            return value != 0 ? value : cgEvent.getDoubleValueField(field2)
        }
        let (target, cleared) = turnsToHorizontal ? (axis2, axis1) : (axis1, axis2)
        // 縦の「下へ」は負、横の「左へ」は正なので、横にするときは符号を反転する
        let sign: Double = turnsToHorizontal ? -1 : 1
        for field in cleared {
            cgEvent.setDoubleValueField(field, value: 0)
        }
        for (field, delta) in zip(target, deltas) {
            cgEvent.setDoubleValueField(field, value: delta * sign)
        }
        // 残しておくと、もう一度縦横を入れ替えられてしまう
        cgEvent.flags.remove(.maskShift)
        return NSEvent(cgEvent: cgEvent)
    }

    // MARK: - Gesture Handling

    override func magnify(with event: NSEvent) {
        super.magnify(with: event)
        // ピンチジェスチャー終了時のみ処理
        if event.phase == .ended || event.phase == .cancelled {
            currentMagnification = magnification
            updateTextContainerSize()
            updateScaleDisplay()
            postMagnificationNotification()
        } else if event.phase == .changed {
            // ジェスチャー中も通知を送る（行番号表示更新のため）
            currentMagnification = magnification
            updateScaleDisplay()
            postMagnificationNotification()
        }
    }

    // MARK: - Helper Methods

    private func updateTextContainerSize() {
        // autoAdjustsContainerSizeOnFrameChangeがfalseの場合は、
        // EditorWindowControllerがコンテナサイズを管理するため、ここでは何もしない
        guard autoAdjustsContainerSizeOnFrameChange else { return }

        guard let textView = documentView as? NSTextView,
              let textContainer = textView.textContainer else {
            return
        }

        let isVertical = textView.layoutOrientation == .vertical
        let containerInset = textView.textContainerInset

        // 注: 以前「macOS 26 ルーラー補正」として scrollerWidth を追加減算していたが、
        // contentView.frame は既にスクロールバー/ルーラー分が除外済みなので二重減算になり、
        // 行末とウィンドウ枠の間に余分な隙間が出ていた。削除済み。

        if isVertical {
            // 縦書き時: 行の長さを調整
            // 縦書きでは containerSize.width が行の長さ（画面上の高さ方向）を表す
            // 水平スクロールは文章の進行に必要なので、textViewの幅は制限しない
            let availableHeight = contentView.frame.height / magnification
            // containerInset 分だけ引けば、lineFragmentPadding 分は
            // コンテナ内部で処理されるため、ウィンドウ枠ぎりぎりまで行が伸びる。
            let expectedContainerWidth = availableHeight - (containerInset.height * 2)

            if expectedContainerWidth > 0 {
                textContainer.containerSize = NSSize(width: expectedContainerWidth, height: CGFloat.greatestFiniteMagnitude)
                textView.setFrameSize(NSSize(width: textView.frame.width, height: availableHeight))
            }
        } else {
            // 横書き時: 幅を調整
            let availableWidth = contentView.frame.width / magnification
            // containerInset 分だけ引けば、lineFragmentPadding 分は
            // コンテナ内部で処理されるため、ウィンドウ枠ぎりぎりまで行が伸びる。
            let expectedContainerWidth = availableWidth - (containerInset.width * 2)

            if expectedContainerWidth > 0 {
                textContainer.containerSize = NSSize(width: expectedContainerWidth, height: CGFloat.greatestFiniteMagnitude)
                textView.setFrameSize(NSSize(width: availableWidth, height: textView.frame.height))
            }
        }
    }
}

// MARK: - ScaleMenuDelegate

extension ScalingScrollView: ScaleMenuDelegate {
    func scaleMenuDidSelectScale(_ scale: Int) {
        // 書類ウインドウでは、倍率を変えても上端の行を保つ
        // (EditorWindowController.performZoomKeepingTopLine 参照)
        if let controller = window?.windowController as? EditorWindowController {
            controller.performZoomKeepingTopLine {
                setZoomLevel(CGFloat(scale) / 100.0)
            }
        } else {
            setZoomLevel(CGFloat(scale) / 100.0)
        }
    }
}

