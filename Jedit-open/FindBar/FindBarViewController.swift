//
//  FindBarViewController.swift
//  Jedit-open
//
//  Xcode 風のカスタム Find Bar。検索・置換・正規表現・検索履歴・パターン保存をサポート。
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

// MARK: - FindBarDelegate

protocol FindBarDelegate: AnyObject {
    func findBarCurrentTextView() -> NSTextView?
    func findBarTextStorage() -> NSTextStorage?
    func findBarAllLayoutManagers() -> [NSLayoutManager]
    func findBarDidClose()
}

// MARK: - FindBarViewController

class FindBarViewController: NSViewController, NSSearchFieldDelegate, NSTextFieldDelegate {

    // MARK: - UI Elements

    private let containerView = NSView()
    private let findRow = NSView()
    private let replaceRow = NSView()

    // Find row
    private let searchField: NSSearchField = FindSearchField()
    private let insertPatternButton = NSButton()
    private let leftArrowButton = NSButton()
    private let rightArrowButton = NSButton()
    private let matchCountLabel = NSTextField(labelWithString: "")
    private let caseSensitiveToggle = NSButton()
    private let regexToggle = NSButton()
    private let regexHelpButton = NSButton()
    private let wholeWordToggle = NSButton()
    private let wrapAroundToggle = NSButton()
    private let doneButton = NSButton()

    // Replace row
    private let replaceField: NSTextField = FindReplaceField()
    private let replaceButton = NSButton()
    private let replaceInSelectionButton = NSButton()
    private let replaceAllButton = NSButton()
    private let replaceAndFindButton = NSButton()

    // MARK: - State

    private(set) var isReplaceMode: Bool = false
    private(set) var currentResult: FindResult = .empty

    /// 縦書きか。縦書きの本文は右から左へ進むので、左の矢印を「次を検索」、右の矢印を「前を検索」にする。
    var isVerticalLayout: Bool = false {
        didSet {
            if isVerticalLayout != oldValue && isViewLoaded { configureArrowButtons() }
        }
    }

    // MARK: - Dependencies

    weak var delegate: FindBarDelegate?
    private let findEngine = FindEngine()
    private let highlightManager = FindHighlightManager()
    private let historyManager = SearchHistoryManager.shared

    // MARK: - Layout

    private var barHeightConstraint: NSLayoutConstraint!
    private var replaceRowHeightConstraint: NSLayoutConstraint!
    /// 置換フィールドの leading 制約。検索フィールドのテキスト位置（虫眼鏡アイコン分内側）に
    /// 揃えるため、レイアウト時に動的に更新する。
    private var replaceFieldLeadingConstraint: NSLayoutConstraint!
    /// 行の高さの下限。標準のフォントではこの値になる。
    private static let minimumRowHeight: CGFloat = 28
    /// 入力欄の上下に空ける余白 (行の高さ = 入力欄の高さ + これ)。
    private static let fieldVerticalMargin: CGFloat = 6
    /// 行の高さ。検索欄のフォント設定 (FindFieldFont) で大きな文字が選ばれると広がる。
    private var findRowHeight: CGFloat = FindBarViewController.minimumRowHeight
    private var replaceRowHeight: CGFloat = FindBarViewController.minimumRowHeight
    private var findRowHeightConstraint: NSLayoutConstraint!
    /// 入力欄の高さ。標準の高さに収まらないフォントのときだけ有効にする。
    private var searchFieldHeightConstraint: NSLayoutConstraint!
    private var replaceFieldHeightConstraint: NSLayoutConstraint!
    /// 適用済みのフォント設定。UserDefaults の無関係な変更を読み飛ばすのに使う。
    private var appliedFieldFontSignature: String?
    private static let verticalPadding: CGFloat = 4

    // MARK: - Text Change Observation

    private var textStorageObserver: Any?

    // MARK: - Incremental Search Debounce

    /// この文字数を超える書類では、1 キーストロークごとの検索を遅延させてまとめる。
    /// performIncrementalSearch() は全文走査に加えて全マッチへ temporary attribute を
    /// 付け直すため、コストはマッチ数に比例する。検索語が 1 文字のときにマッチ数が
    /// 最大になり、まさに入力し始めが最も重くなる。
    private static let incrementalSearchDebounceThreshold = 100_000
    private static let incrementalSearchDebounceDelay: TimeInterval = 0.2

    private var pendingIncrementalSearch: DispatchWorkItem?

    // MARK: - Lifecycle

    override func loadView() {
        // NSVisualEffectView でダークモード対応の背景を実現
        let effectView = NSVisualEffectView()
        effectView.translatesAutoresizingMaskIntoConstraints = false
        effectView.material = .titlebar
        effectView.blendingMode = .withinWindow
        effectView.state = .followsWindowActiveState
        view = effectView

        setupFindRow()
        setupReplaceRow()
        setupLayout()
        setupSearchFieldMenu()
        loadSavedOptions()
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        // 履歴は他ウィンドウの検索バーやマルチ検索（Pro）と共有している。
        // よそで更新されたらメニューを作り直す。
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleSearchHistoryDidChange(_:)),
            name: SearchHistoryManager.historyDidChangeNotification,
            object: nil
        )
        // 検索欄のフォント設定 (設定 > 一般 > 詳細) の変更に追従する
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleUserDefaultsDidChange(_:)),
            name: UserDefaults.didChangeNotification,
            object: nil
        )
    }

    @objc private func handleSearchHistoryDidChange(_ notification: Notification) {
        setupSearchFieldMenu()
    }

    override func viewDidLayout() {
        super.viewDidLayout()
        alignReplaceFieldLeadingWithSearchField()
    }

    /// 検索フィールド（NSSearchField）の虫眼鏡アイコン分のテキスト先頭インセットを測定し、
    /// 置換フィールドの leading オフセットに反映して両フィールドの先頭文字位置を揃える。
    private func alignReplaceFieldLeadingWithSearchField() {
        guard let cell = searchField.cell as? NSSearchFieldCell else { return }
        let bounds = searchField.bounds
        guard bounds.width > 0 else { return }
        let searchTextX = cell.searchTextRect(forBounds: bounds).minX
        let replaceTextX = replaceField.cell?.titleRect(forBounds: replaceField.bounds).minX ?? 0
        let offset = searchTextX - replaceTextX
        if abs(replaceFieldLeadingConstraint.constant - offset) > 0.5 {
            replaceFieldLeadingConstraint.constant = offset
        }
    }

    deinit {
        pendingIncrementalSearch?.cancel()
        if let observer = textStorageObserver {
            NotificationCenter.default.removeObserver(observer)
        }
        // selector ベース observer は self が target なので一括除去で安全。
        NotificationCenter.default.removeObserver(self)
    }

    // MARK: - Public Interface

    func setReplaceMode(_ enabled: Bool) {
        isReplaceMode = enabled
        updateReplaceRowVisibility(animated: false)
        setupSearchFieldMenu()
        updateReplaceInSelectionEnabled()
    }

    func setSearchText(_ text: String) {
        searchField.stringValue = text
        performIncrementalSearch()
    }

    /// 「選択部分を置換に使用」用: 置換フィールドに文字列を設定する。
    func setReplaceText(_ text: String) {
        replaceField.stringValue = text
    }

    /// Help 検索用: 大文字小文字を区別せず、正規表現オフでテキストを設定して検索
    func setSearchTextCaseInsensitive(_ text: String) {
        findEngine.options.caseSensitive = false
        caseSensitiveToggle.state = .off
        updateToggleAppearance(caseSensitiveToggle)

        findEngine.options.useRegex = false
        regexToggle.state = .off
        wholeWordToggle.isEnabled = true
        updateToggleAppearance(regexToggle)

        searchField.stringValue = text
        performIncrementalSearch()
    }

    /// 外部（マルチ検索結果のジャンプ等）から検索文字列とオプションを設定し、
    /// Find All（全件ハイライト）を実行する。
    /// `wholeWord` を省略した場合は強制 OFF。Find バーに残った前回設定が
    /// 紛れ込まないよう、関連トグルもまとめて上書きする。
    func setSearchText(_ text: String,
                       caseSensitive: Bool,
                       useRegex: Bool,
                       wholeWord: Bool = false) {
        findEngine.options.caseSensitive = caseSensitive
        caseSensitiveToggle.state = caseSensitive ? .on : .off
        updateToggleAppearance(caseSensitiveToggle)

        findEngine.options.useRegex = useRegex
        regexToggle.state = useRegex ? .on : .off
        updateToggleAppearance(regexToggle)

        // 正規表現 ON の間は Whole Word を強制 OFF（Find バーの内部仕様）
        let effectiveWholeWord = useRegex ? false : wholeWord
        findEngine.options.wholeWord = effectiveWholeWord
        wholeWordToggle.state = effectiveWholeWord ? .on : .off
        wholeWordToggle.isEnabled = !useRegex
        updateToggleAppearance(wholeWordToggle)

        updateSearchFieldAppearance()

        searchField.stringValue = text
        performIncrementalSearch()
    }

    /// 現在のマッチ位置へスクロールして選択・点滅表示する
    func scrollToCurrentMatch() {
        guard !currentResult.isEmpty, let textView = delegate?.findBarCurrentTextView() else { return }
        let range = currentResult.ranges[currentResult.currentIndex]

        // テキストレイアウトを強制してスクロール位置を確定させる
        if let layoutManager = textView.layoutManager, let _ = textView.textContainer {
            let glyphRange = layoutManager.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
            layoutManager.ensureLayout(forGlyphRange: glyphRange)
        }

        selectAndScrollTo(range: range, in: textView)
    }

    func focusSearchField() {
        updateReplaceInSelectionEnabled()
        view.window?.makeFirstResponder(searchField)
        // フォーカス後にインクリメンタル検索を確実に実行
        // （既存の検索文字列がある場合にハイライトを表示するため）
        DispatchQueue.main.async { [weak self] in
            self?.updateSearchFieldAppearance()
            self?.performIncrementalSearch()
        }
    }

    /// 「選択部分を置換に使用」用: 置換フィールドにフォーカスを移す。
    func focusReplaceField() {
        guard isReplaceMode else {
            focusSearchField()
            return
        }
        updateReplaceInSelectionEnabled()
        view.window?.makeFirstResponder(replaceField)
        // 既存の検索文字列がある場合にハイライトを表示するため
        DispatchQueue.main.async { [weak self] in
            self?.updateSearchFieldAppearance()
            self?.performIncrementalSearch()
        }
    }

    func clearSearch() {
        highlightManager.clearAllHighlights()
        currentResult = .empty
        updateMatchCountLabel()

        // テキスト変更の監視を解除（検索バーを閉じた後にインクリメンタルサーチが発動するのを防止）
        if let observer = textStorageObserver {
            NotificationCenter.default.removeObserver(observer)
            textStorageObserver = nil
        }
    }

    // MARK: - Actions

    @objc func findNext(_ sender: Any? = nil) {
        guard let textView = delegate?.findBarCurrentTextView() else { return }
        let searchText = searchField.stringValue
        guard !searchText.isEmpty else { return }

        addToRecentSearches(searchText)
        findEngine.searchText = searchText

        let startLocation = NSMaxRange(textView.selectedRange())
        if let range = findEngine.findNext(in: textView.string, from: startLocation) {
            selectAndScrollTo(range: range, in: textView)
            updateCurrentMatchIndex(for: range)
        } else {
            NSSound.beep()
            revealCurrentMatch(in: textView)
            updateMatchCountLabel()
        }
    }

    @objc func findPrevious(_ sender: Any? = nil) {
        guard let textView = delegate?.findBarCurrentTextView() else { return }
        let searchText = searchField.stringValue
        guard !searchText.isEmpty else { return }

        addToRecentSearches(searchText)
        findEngine.searchText = searchText

        let startLocation = textView.selectedRange().location
        if let range = findEngine.findPrevious(in: textView.string, from: startLocation) {
            selectAndScrollTo(range: range, in: textView)
            updateCurrentMatchIndex(for: range)
        } else {
            NSSound.beep()
            revealCurrentMatch(in: textView)
            updateMatchCountLabel()
        }
    }

    /// 次 (前) のマッチが見つからなかったときに、現在のマッチを画面内に戻す。
    /// ヒットが 1 件だけでラップアラウンドが無効な場合、そのマッチが選択済みだと
    /// findNext/findPrevious は nil を返す。手動スクロールでヒット箇所を画面外に
    /// 追いやった状態でジャンプ操作をしても何も起きないように見えるため、
    /// 選択は変えずに表示位置だけ復帰させる。
    private func revealCurrentMatch(in textView: NSTextView) {
        let length = textView.textStorage?.length ?? 0
        guard let currentRange = currentResult.currentRange,
              currentRange.location + currentRange.length <= length else { return }
        // 選択を変えずに表示だけ戻すので、明示的な可視化要求として投げる
        // (通常の scrollRangeToVisible では自動補正扱いで捨てられる)
        textView.jeditRevealRange(currentRange)
        textView.showFindIndicator(for: currentRange)
    }

    @objc private func replaceOne(_ sender: Any?) {
        guard let textView = delegate?.findBarCurrentTextView() else { return }
        let selectedRange = textView.selectedRange()

        // 選択範囲が現在のマッチと一致する場合のみ置換
        if let currentRange = currentResult.currentRange,
           NSEqualRanges(selectedRange, currentRange) {
            findEngine.replaceText = replaceField.stringValue
            historyManager.addReplaceTerm(replaceField.stringValue)
            historyManager.addReplaceEntry(currentHistoryEntry(searchText: searchField.stringValue))

            if findEngine.replaceMatch(in: textView, at: selectedRange) != nil {
                // 置換後に次のマッチへ移動
                performIncrementalSearch()
                findNext()
            }
        } else {
            // 現在のマッチが選択されていなければ、まず次を検索
            findNext()
        }
    }

    @objc private func replaceAll(_ sender: Any?) {
        guard let textView = delegate?.findBarCurrentTextView() else { return }
        let searchText = searchField.stringValue
        guard !searchText.isEmpty else { return }

        findEngine.searchText = searchText
        findEngine.replaceText = replaceField.stringValue
        addToRecentSearches(searchText)
        historyManager.addReplaceTerm(replaceField.stringValue)
        historyManager.addReplaceEntry(currentHistoryEntry(searchText: searchText))

        let count = findEngine.replaceAll(in: textView)
        performIncrementalSearch()

        // 置換結果を一時的にラベルに表示
        if count > 0 {
            matchCountLabel.stringValue = "\(count) replaced"
        }
    }

    /// 「選択域」ボタン: 書類側の選択範囲内に収まるマッチだけを置換する。
    @objc private func replaceAllInSelection(_ sender: Any?) {
        guard let textView = delegate?.findBarCurrentTextView() else { return }
        let searchText = searchField.stringValue
        let selection = textView.selectedRange()
        guard !searchText.isEmpty, selection.length > 0 else {
            NSSound.beep()
            return
        }

        findEngine.searchText = searchText
        findEngine.replaceText = replaceField.stringValue
        addToRecentSearches(searchText)
        historyManager.addReplaceTerm(replaceField.stringValue)
        historyManager.addReplaceEntry(currentHistoryEntry(searchText: searchText))

        let count = findEngine.replaceAll(in: textView, within: selection)
        performIncrementalSearch()

        // 置換結果を一時的にラベルに表示
        if count > 0 {
            matchCountLabel.stringValue = "\(count) replaced"
        }
    }

    @objc private func replaceAndFind(_ sender: Any?) {
        replaceOne(sender)
    }

    @objc private func toggleCaseSensitive(_ sender: NSButton) {
        findEngine.options.caseSensitive = (sender.state == .on)
        UserDefaults.standard.set(sender.state == .on, forKey: UserDefaults.Keys.findCaseSensitive)
        updateToggleAppearance(sender)
        performIncrementalSearch()
    }

    @objc private func toggleRegex(_ sender: NSButton) {
        findEngine.options.useRegex = (sender.state == .on)
        UserDefaults.standard.set(sender.state == .on, forKey: UserDefaults.Keys.findUseRegex)
        updateToggleAppearance(sender)

        // 正規表現 ON → Whole Word を無効化
        if sender.state == .on {
            findEngine.options.wholeWord = false
            wholeWordToggle.state = .off
            wholeWordToggle.isEnabled = false
            updateToggleAppearance(wholeWordToggle)
        } else {
            wholeWordToggle.isEnabled = true
        }

        updateSearchFieldAppearance()
        performIncrementalSearch()
    }

    @objc private func toggleWholeWord(_ sender: NSButton) {
        findEngine.options.wholeWord = (sender.state == .on)
        UserDefaults.standard.set(sender.state == .on, forKey: UserDefaults.Keys.findWholeWord)
        updateToggleAppearance(sender)
        performIncrementalSearch()
    }

    @objc private func toggleWrapAround(_ sender: NSButton) {
        findEngine.options.wrapAround = (sender.state == .on)
        UserDefaults.standard.set(sender.state == .on, forKey: UserDefaults.Keys.findWrapAround)
        updateToggleAppearance(sender)
    }

    /// NSSearchField のアクション（Recent Searches メニューから選択された時に呼ばれる）
    @objc private func searchFieldAction(_ sender: NSSearchField) {
        updateSearchFieldAppearance()
        performIncrementalSearch()
    }

    @objc private func closeFindBar(_ sender: Any?) {
        clearSearch()
        delegate?.findBarDidClose()
    }

    @objc private func showInsertPatternMenu(_ sender: NSButton) {
        let menu = NSMenu()

        // --- 特殊文字セクション ---
        let specialHeader = NSMenuItem(title: "Special Characters".localized, action: nil, keyEquivalent: "")
        specialHeader.isEnabled = false
        menu.addItem(specialHeader)

        let specialCharacters: [(symbol: String, title: String, insertion: String)] = [
            ("▸", "Tab", "\\t"),
            ("↩", "Return", "\\n"),
            ("↓", "Line Separator", "\\x{2028}"),
            ("╍", "Page Break", "\\f"),
        ]

        for item in specialCharacters {
            let menuItem = NSMenuItem()
            menuItem.attributedTitle = makePatternMenuTitle(symbol: item.symbol, title: item.title.localized)
            menuItem.representedObject = item.insertion
            menuItem.target = self
            menuItem.action = #selector(insertRegexPatternFromMenu(_:))
            menu.addItem(menuItem)
        }

        menu.addItem(.separator())

        // --- 正規表現パターンセクション ---
        let regexHeader = NSMenuItem(title: "Regex Patterns".localized, action: nil, keyEquivalent: "")
        regexHeader.isEnabled = false
        menu.addItem(regexHeader)

        let regexPatterns: [(symbol: String, title: String, insertion: String)] = [
            ("Any", "Any Characters", "."),
            ("Word", "Any Word Characters", "\\w"),
            ("Break", "Word Break", "\\b"),
            ("", "White Space", "\\s"),
            ("#", "Digits", "\\d"),
        ]

        for item in regexPatterns {
            let menuItem = NSMenuItem()
            menuItem.attributedTitle = makePatternMenuTitle(symbol: item.symbol.localized, title: item.title.localized)
            menuItem.representedObject = item.insertion
            menuItem.target = self
            menuItem.action = #selector(insertRegexPatternFromMenu(_:))
            menu.addItem(menuItem)
        }

        menu.addItem(.separator())

        // --- 定型パターンセクション ---
        let templatePatterns: [(symbol: String, title: String, insertion: String)] = [
            ("Email", "Email Address", "[a-zA-Z0-9._%+\\-]+@[a-zA-Z0-9.\\-]+\\.[a-zA-Z]{2,}"),
            ("URL", "Web Address", "https?://[\\w\\-]+(\\.[\\w\\-]+)+[\\w.,@?^=%&:/~+#\\-]*"),
            ("Phone", "Phone Number", "[\\d\\-().+\\s]{7,}"),
        ]

        for item in templatePatterns {
            let menuItem = NSMenuItem()
            menuItem.attributedTitle = makePatternMenuTitle(symbol: item.symbol.localized, title: item.title.localized)
            menuItem.representedObject = item.insertion
            menuItem.target = self
            menuItem.action = #selector(insertRegexPatternFromMenu(_:))
            menu.addItem(menuItem)
        }

        // ボタンの下にメニューを表示
        let point = NSPoint(x: 0, y: sender.bounds.maxY + 2)
        menu.popUp(positioning: nil, at: point, in: sender)
    }

    /// メニュー項目のシンボル + タイトルの属性付き文字列を生成
    private func makePatternMenuTitle(symbol: String, title: String) -> NSAttributedString {
        let result = NSMutableAttributedString()

        // シンボル部分（固定幅フォント、グレー）
        let symbolAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedSystemFont(ofSize: 12, weight: .medium),
            .foregroundColor: NSColor.secondaryLabelColor,
        ]
        let symbolStr = NSAttributedString(string: symbol.padding(toLength: max(symbol.count, 8), withPad: " ", startingAt: 0), attributes: symbolAttrs)
        result.append(symbolStr)

        // スペース
        result.append(NSAttributedString(string: "  "))

        // タイトル部分
        let titleAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.menuFont(ofSize: 13),
        ]
        result.append(NSAttributedString(string: title, attributes: titleAttrs))

        return result
    }

    @objc private func insertPatternFromMenu(_ sender: NSMenuItem) {
        guard let pattern = sender.representedObject as? String else { return }

        // 現在フォーカスのあるフィールドに挿入
        let targetField: NSControl
        if let firstResponder = view.window?.firstResponder as? NSTextView,
           firstResponder == replaceField.currentEditor() {
            targetField = replaceField
        } else {
            targetField = searchField
        }

        // フィールドエディタを取得して挿入
        if let fieldEditor = targetField.currentEditor() as? NSTextView {
            let selectedRange = fieldEditor.selectedRange()
            fieldEditor.insertText(pattern, replacementRange: selectedRange)
        } else {
            // フィールドエディタがない場合は末尾に追加
            if targetField === searchField {
                searchField.stringValue += pattern
            } else {
                replaceField.stringValue += pattern
            }
        }

        // 検索フィールドの場合はインクリメンタル検索を実行
        if targetField === searchField {
            updateSearchFieldAppearance()
            performIncrementalSearch()
        }
    }

    @objc private func insertRegexPatternFromMenu(_ sender: NSMenuItem) {
        // 正規表現オプションを自動的にオンにする
        enableRegexMode()

        // パターンを挿入（共通処理を呼び出し）
        insertPatternFromMenu(sender)
    }

    /// 正規表現をオンにし、Whole Word をオフ・無効にする。既にオンなら何もしない。
    private func enableRegexMode() {
        guard !findEngine.options.useRegex else { return }
        findEngine.options.useRegex = true
        UserDefaults.standard.set(true, forKey: UserDefaults.Keys.findUseRegex)
        regexToggle.state = .on
        updateToggleAppearance(regexToggle)

        // Whole Word を無効化
        findEngine.options.wholeWord = false
        UserDefaults.standard.set(false, forKey: UserDefaults.Keys.findWholeWord)
        wholeWordToggle.state = .off
        wholeWordToggle.isEnabled = false
        updateToggleAppearance(wholeWordToggle)
    }

    /// 検索欄・置換欄に途中で改行を含む文字列 (前後の改行は除去済み) がペーストされた
    /// ときの処理。正規表現モードへ切り替え、ペーストした文字どおりに検索・置換される
    /// 正規表現 (改行は `\n`) を挿入させる。
    ///
    /// 正規表現が既にオンでもエスケープする。オンの状態は次回以降も残るので、
    /// オンかどうかで扱いを変えると、続けてペーストした 2 つ目の欄だけ
    /// `$` や `(` が特別な意味を持ってしまう。
    ///
    /// オフだった場合は、両方の欄に入っていた文字列も正規表現に書き換えて、
    /// 切り替えの前後で意味が変わらないようにする。
    private func multilinePaste(of text: String, isReplacement: Bool) -> FindFieldEditor.MultilinePaste {
        let convert: @MainActor (String) -> String = isReplacement
            ? FindEngine.regexReplacement(insertingLiteral:)
            : FindEngine.regexPattern(matchingLiteral:)
        guard !findEngine.options.useRegex else {
            return .init(text: convert(text), convertExisting: nil)
        }

        let wasWholeWord = findEngine.options.wholeWord
        enableRegexMode()

        // もう一方の欄。こちらはフォーカスがないので stringValue を直接書き換える
        if isReplacement {
            let searchText = searchField.stringValue
            if !searchText.isEmpty {
                let pattern = FindEngine.regexPattern(matchingLiteral: searchText)
                // Whole Word はオフになるので、パターン側に単語境界を書いて引き継ぐ
                searchField.stringValue = wasWholeWord ? "\\b\(pattern)\\b" : pattern
            }
            // 検索欄の controlTextDidChange は来ないので、色と検索結果をここで更新する
            findEngine.searchText = searchField.stringValue
            updateSearchFieldAppearance()
            performIncrementalSearch()
        } else {
            replaceField.stringValue = FindEngine.regexReplacement(insertingLiteral: replaceField.stringValue)
        }
        return .init(text: convert(text), convertExisting: convert)
    }

    @objc private func showRegexHelp(_ sender: Any?) {
        RegexHelpPresenter.show()
    }

    @objc private func toggleReplaceMode(_ sender: Any?) {
        let savedSearchText = searchField.stringValue
        isReplaceMode.toggle()
        updateReplaceRowVisibility(animated: true)
        setupSearchFieldMenu()

        // NSSearchField のメニューから呼ばれた場合、stringValue が上書きされるため復元
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            if self.searchField.stringValue != savedSearchText {
                self.searchField.stringValue = savedSearchText
                self.updateSearchFieldAppearance()
                self.performIncrementalSearch()
            }
        }
    }

    // MARK: - Save / Load Patterns

    @objc private func saveCurrentPattern(_ sender: Any?) {
        let alert = NSAlert()
        alert.messageText = "Save Search Pattern".localized
        alert.informativeText = "Enter a name for this pattern:".localized
            + "\n\n"
            + "Tip: Option-click a saved pattern in the menu to delete it.".localized
        alert.addButton(withTitle: "Save".localized)
        alert.addButton(withTitle: "Cancel".localized)

        let nameField = NSTextField(frame: NSRect(x: 0, y: 0, width: 250, height: 24))
        nameField.placeholderString = "Pattern name".localized
        alert.accessoryView = nameField

        guard let window = view.window else { return }
        alert.beginSheetModal(for: window) { [weak self] response in
            guard response == .alertFirstButtonReturn,
                  let self = self else { return }
            let name = nameField.stringValue
            guard !name.isEmpty else { return }

            let pattern = SavedPattern(
                name: name,
                searchText: self.searchField.stringValue,
                replaceText: self.replaceField.stringValue,
                caseSensitive: self.findEngine.options.caseSensitive,
                useRegex: self.findEngine.options.useRegex,
                wholeWord: self.findEngine.options.wholeWord
            )
            self.historyManager.savePattern(pattern)
            self.setupSearchFieldMenu()
        }
    }

    @objc private func loadSavedPattern(_ sender: NSMenuItem) {
        guard let pattern = sender.representedObject as? SavedPattern else { return }

        // Option キーが押されている場合は削除
        if NSApp.currentEvent?.modifierFlags.contains(.option) == true {
            historyManager.deletePattern(named: pattern.name)
            setupSearchFieldMenu()
            return
        }

        // Replace 文字列の有無に応じて Replace 行を開閉
        let shouldShowReplace = !pattern.replaceText.isEmpty
        if isReplaceMode != shouldShowReplace {
            isReplaceMode = shouldShowReplace
            updateReplaceRowVisibility(animated: true)
            setupSearchFieldMenu()
        }

        findEngine.options.caseSensitive = pattern.caseSensitive
        findEngine.options.useRegex = pattern.useRegex
        findEngine.options.wholeWord = pattern.useRegex ? false : pattern.wholeWord

        caseSensitiveToggle.state = findEngine.options.caseSensitive ? .on : .off
        regexToggle.state = findEngine.options.useRegex ? .on : .off
        wholeWordToggle.state = findEngine.options.wholeWord ? .on : .off
        wholeWordToggle.isEnabled = !findEngine.options.useRegex

        updateToggleAppearance(caseSensitiveToggle)
        updateToggleAppearance(regexToggle)
        updateToggleAppearance(wholeWordToggle)

        // NSSearchField がメニュー選択後に stringValue を上書きするため、
        // 次のランループで値を再設定する
        let searchText = pattern.searchText
        let replaceText = pattern.replaceText
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            self.searchField.stringValue = searchText
            self.replaceField.stringValue = replaceText
            self.updateSearchFieldAppearance()
            self.performIncrementalSearch()
        }
    }

    @objc private func loadRecentSearchEntry(_ sender: NSMenuItem) {
        guard let entry = sender.representedObject as? RecentSearchEntry else { return }

        // Option キーが押されている場合は削除
        if NSApp.currentEvent?.modifierFlags.contains(.option) == true {
            historyManager.removeSearchEntry(searchText: entry.searchText)
            setupSearchFieldMenu()
            return
        }

        let searchText = entry.searchText
        let replaceText = entry.replaceText

        // Replace 文字列の有無に応じて Replace 行を開閉
        let shouldShowReplace = !replaceText.isEmpty
        if isReplaceMode != shouldShowReplace {
            isReplaceMode = shouldShowReplace
            updateReplaceRowVisibility(animated: true)
            setupSearchFieldMenu()
        }

        applyHistoryOptions(of: entry)

        // NSSearchField がメニュー選択後に stringValue を上書きするため、
        // 次のランループで値を再設定する
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            self.searchField.stringValue = searchText
            self.replaceField.stringValue = replaceText
            self.updateSearchFieldAppearance()
            self.performIncrementalSearch()
        }
    }

    @objc private func clearRecentSearchEntries(_ sender: Any?) {
        let savedSearchText = searchField.stringValue
        historyManager.clearSearchEntries()
        historyManager.clearReplaceEntries()
        historyManager.clearSearchHistory()
        historyManager.clearReplaceHistory()
        searchField.recentSearches = []
        setupSearchFieldMenu()

        // NSSearchField のメニューから呼ばれた場合、stringValue が上書きされるため復元
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            if self.searchField.stringValue != savedSearchText {
                self.searchField.stringValue = savedSearchText
                self.performIncrementalSearch()
            }
        }
    }

    // MARK: - NSSearchFieldDelegate / NSTextFieldDelegate

    func controlTextDidChange(_ obj: Notification) {
        guard let field = obj.object as? NSControl else { return }

        if field === searchField {
            // 自前描画のプレースホルダは、空になった/文字が入った瞬間に描き直す必要がある
            searchField.needsDisplay = true
            updateSearchFieldAppearance()
            scheduleIncrementalSearch()
        } else if field === replaceField {
            if findEngine.options.useRegex {
                applyRegexSyntaxColoring(to: replaceField, isReplacement: true)
            }
        }
    }

    func controlTextDidEndEditing(_ obj: Notification) {
        guard let field = obj.object as? NSControl else { return }

        if field === searchField {
            // フォーカスが外れた後も色を残すため attributedStringValue を更新
            if findEngine.options.useRegex {
                DispatchQueue.main.async { [weak self] in
                    self?.applyRegexSyntaxColoring(to: self!.searchField, isReplacement: false)
                }
            }
            let text = searchField.stringValue
            if !text.isEmpty {
                addToRecentSearches(text)
            }
        } else if field === replaceField {
            if findEngine.options.useRegex {
                DispatchQueue.main.async { [weak self] in
                    self?.applyRegexSyntaxColoring(to: self!.replaceField, isReplacement: true)
                }
            }
            let text = replaceField.stringValue
            if !text.isEmpty {
                historyManager.addReplaceTerm(text)
            }
        }
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        if commandSelector == #selector(insertNewline(_:)) {
            if control === searchField {
                // Enter → Find Next, Shift+Enter → Find Previous
                if NSApp.currentEvent?.modifierFlags.contains(.shift) == true {
                    findPrevious()
                } else {
                    findNext()
                }
                return true
            } else if control === replaceField {
                replaceAndFind(nil)
                return true
            }
        }

        if commandSelector == #selector(cancelOperation(_:)) {
            closeFindBar(nil)
            return true
        }

        if commandSelector == #selector(insertTab(_:)) {
            if control === searchField && isReplaceMode {
                view.window?.makeFirstResponder(replaceField)
                return true
            }
        }

        if commandSelector == #selector(insertBacktab(_:)) {
            if control === replaceField {
                view.window?.makeFirstResponder(searchField)
                return true
            }
        }

        return false
    }

    // MARK: - Text Storage Observation

    func observeTextStorage(_ textStorage: NSTextStorage?) {
        // 旧 block-based token のクリーンアップ (互換のため残す)。
        if let observer = textStorageObserver {
            NotificationCenter.default.removeObserver(observer)
            textStorageObserver = nil
        }
        // 現行 (selector ベース) 登録の解除。
        NotificationCenter.default.removeObserver(
            self,
            name: NSTextStorage.didProcessEditingNotification,
            object: nil
        )

        highlightManager.setTextStorage(textStorage)

        guard let textStorage = textStorage else { return }

        // selector ベースで登録し、main queue への async dispatch を回避する
        // (block + queue: .main だと notification.object が textStorage を強参照
        // し、textStorage は textView 関連を間接保持するため、書類クローズ時に
        // 遅延 dealloc → クラッシュ経路の一因となる)。
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleTextStorageDidProcessEditing(_:)),
            name: NSTextStorage.didProcessEditingNotification,
            object: textStorage
        )
        textStorageObserver = nil  // selector ベースに移行 (token は使わない)
    }

    @objc private func handleTextStorageDidProcessEditing(_ notification: Notification) {
        guard let ts = notification.object as? NSTextStorage,
              ts.editedMask.contains(.editedCharacters) else { return }
        // テキスト変更時にハイライトを再計算。
        // didProcessEditing 通知内では layoutManager の glyph ストレージが
        // まだ同期されていないため、次のランループで実行する。
        // この asyncAfter は self を [weak] でしか保持せず textStorage/textView
        // を強参照しないので遅延 dealloc 経路には絡まない。
        DispatchQueue.main.async { [weak self] in
            self?.performIncrementalSearch()
        }
    }

    // MARK: - Selection Observation

    @objc private func handleTextViewDidChangeSelection(_ notification: Notification) {
        updateReplaceInSelectionEnabled()
    }

    /// 「選択域」ボタンは、書類側に長さのある選択範囲があるときだけ有効にする。
    private func updateReplaceInSelectionEnabled() {
        let hasSelection = (delegate?.findBarCurrentTextView()?.selectedRange().length ?? 0) > 0
        replaceInSelectionButton.isEnabled = hasSelection
    }

    // MARK: - Private: Recent Searches

    /// SearchHistoryManager に find/replace ペアを登録し、メニューを更新
    private func addToRecentSearches(_ term: String) {
        guard !term.isEmpty else { return }
        let replaceText = replaceField.stringValue
        historyManager.addSearchEntry(currentHistoryEntry(searchText: term))
        historyManager.addSearchTerm(term)
        if !replaceText.isEmpty {
            historyManager.addReplaceTerm(replaceText)
        }
        setupSearchFieldMenu()
    }

    /// 現在の置換文字列と検索オプション込みの履歴項目を作る
    private func currentHistoryEntry(searchText: String) -> RecentSearchEntry {
        return RecentSearchEntry(
            searchText: searchText,
            replaceText: replaceField.stringValue,
            caseSensitive: findEngine.options.caseSensitive,
            useRegex: findEngine.options.useRegex,
            wholeWord: findEngine.options.wholeWord
        )
    }

    /// 履歴項目に記録された検索オプションをトグルに反映する（未記録のものはそのまま）
    private func applyHistoryOptions(of entry: RecentSearchEntry) {
        if let caseSensitive = entry.caseSensitive {
            findEngine.options.caseSensitive = caseSensitive
        }
        if let useRegex = entry.useRegex {
            findEngine.options.useRegex = useRegex
        }
        if let wholeWord = entry.wholeWord {
            findEngine.options.wholeWord = wholeWord
        }
        if findEngine.options.useRegex {
            findEngine.options.wholeWord = false
        }

        caseSensitiveToggle.state = findEngine.options.caseSensitive ? .on : .off
        regexToggle.state = findEngine.options.useRegex ? .on : .off
        wholeWordToggle.state = findEngine.options.wholeWord ? .on : .off
        wholeWordToggle.isEnabled = !findEngine.options.useRegex

        updateToggleAppearance(caseSensitiveToggle)
        updateToggleAppearance(regexToggle)
        updateToggleAppearance(wholeWordToggle)
    }

    // MARK: - Private: Incremental Search

    /// 検索フィールドへの入力に応じてインクリメンタル検索を行う。
    /// 大きな書類では連続入力をまとめてから 1 回だけ走らせる。通常サイズの
    /// 書類では従来どおり即時実行し、体感の応答性を変えない。
    private func scheduleIncrementalSearch() {
        let length = delegate?.findBarCurrentTextView()?.textStorage?.length ?? 0
        guard length > Self.incrementalSearchDebounceThreshold else {
            performIncrementalSearch()
            return
        }

        pendingIncrementalSearch?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.performIncrementalSearch()
        }
        pendingIncrementalSearch = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.incrementalSearchDebounceDelay,
                                      execute: work)
    }

    private func performIncrementalSearch() {
        // オプション変更や Find Next など、デバウンスを経由しない経路から
        // 呼ばれた場合に、保留中の検索が後から二重に走らないようにする。
        pendingIncrementalSearch?.cancel()
        pendingIncrementalSearch = nil

        let searchText = searchField.stringValue
        findEngine.searchText = searchText

        guard !searchText.isEmpty else {
            highlightManager.clearAllHighlights()
            currentResult = .empty
            updateMatchCountLabel()
            return
        }

        // 正規表現バリデーション
        if findEngine.options.useRegex && !findEngine.validateRegex() {
            highlightManager.clearAllHighlights()
            currentResult = .empty
            matchCountLabel.stringValue = "Invalid regex".localized
            matchCountLabel.textColor = .systemRed
            return
        }

        guard let textView = delegate?.findBarCurrentTextView() else { return }

        let matches = findEngine.findAllMatches(in: textView.string as NSString)

        if matches.isEmpty {
            highlightManager.clearAllHighlights()
            currentResult = FindResult(ranges: [], currentIndex: -1)
            updateMatchCountLabel()

            // 赤背景でマッチなし表示
            searchField.layer?.backgroundColor = NSColor.systemRed.withAlphaComponent(0.1).cgColor
            return
        }

        searchField.layer?.backgroundColor = nil

        // 現在のカーソル位置に最も近いマッチを current にする
        let cursorLocation = textView.selectedRange().location
        var bestIndex = 0
        for (i, range) in matches.enumerated() {
            if range.location >= cursorLocation {
                bestIndex = i
                break
            }
            if i == matches.count - 1 {
                bestIndex = 0 // ラップアラウンド
            }
        }

        currentResult = FindResult(ranges: matches, currentIndex: bestIndex)
        highlightManager.highlightMatches(matches, currentIndex: bestIndex)
        updateMatchCountLabel()
    }

    private func updateCurrentMatchIndex(for range: NSRange) {
        guard !currentResult.isEmpty else { return }

        if let index = currentResult.ranges.firstIndex(where: { NSEqualRanges($0, range) }) {
            currentResult = FindResult(ranges: currentResult.ranges, currentIndex: index)
            highlightManager.updateCurrentMatch(index: index)
            updateMatchCountLabel()
        }
    }

    private func selectAndScrollTo(range: NSRange, in textView: NSTextView) {
        textView.setSelectedRange(range)
        textView.scrollRangeToVisible(range)

        // 見つかった箇所を黄色で一時的に点滅表示（macOS 標準のバウンスアニメーション）
        textView.showFindIndicator(for: range)

        // Find Pasteboard にコピー（macOS 標準動作）
        let findPasteboard = NSPasteboard(name: .find)
        findPasteboard.clearContents()
        findPasteboard.setString(searchField.stringValue, forType: .string)
    }

    // MARK: - Private: UI Update

    private func updateMatchCountLabel() {
        matchCountLabel.textColor = .secondaryLabelColor

        if searchField.stringValue.isEmpty {
            matchCountLabel.stringValue = ""
        } else if currentResult.isEmpty {
            matchCountLabel.stringValue = "No matches".localized
            matchCountLabel.textColor = .systemRed
        } else {
            let current = currentResult.currentIndex + 1
            let total = currentResult.count
            matchCountLabel.stringValue = "\(current) / \(total)"
        }
    }

    /// 入力欄にカーソルが入った直後に、正規表現のカラーリングを付け直す。
    ///
    /// 編集を始めるとフィールドエディタには欄の文字列が素のまま (色なしで) 入る。
    /// 色は文字を打つかフォーカスを外すまで付け直されないので、クリックや Tab で
    /// 欄を移っただけだとモノクロになる。フィールドエディタの準備が済んでから
    /// 色を乗せるため、次のランループに回す。
    private func recolorAfterBeginEditing() {
        guard findEngine.options.useRegex else { return }
        DispatchQueue.main.async { [weak self] in
            self?.updateSearchFieldAppearance()
        }
    }

    private func updateSearchFieldAppearance() {
        searchField.wantsLayer = true

        if findEngine.options.useRegex {
            // 正規表現モードの場合、バリデーション
            if !searchField.stringValue.isEmpty && !findEngine.validateRegex() {
                searchField.layer?.backgroundColor = NSColor.systemRed.withAlphaComponent(0.1).cgColor
            } else {
                searchField.layer?.backgroundColor = nil
            }
            // シンタックスカラーリングを適用（検索・置換両方）
            applyRegexSyntaxColoring(to: searchField, isReplacement: false)
            applyRegexSyntaxColoring(to: replaceField, isReplacement: true)
        } else {
            searchField.layer?.backgroundColor = nil
            // 通常モードではカラーリングをクリア
            clearRegexSyntaxColoring(field: searchField)
            clearRegexSyntaxColoring(field: replaceField)
        }
    }

    /// 指定フィールドにシンタックスカラーリングを適用。
    /// フォーカス中は field editor の textStorage を直接書き換えてキャレット位置を保つ。
    /// フォーカスが外れても色が残るよう、フィールド自身の attributedStringValue にも反映する。
    private func applyRegexSyntaxColoring(to field: NSTextField, isReplacement: Bool) {
        let text = field.stringValue
        guard !text.isEmpty else {
            clearRegexSyntaxColoring(field: field)
            return
        }

        let defaultColor: NSColor
        if field.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua {
            defaultColor = .white
        } else {
            defaultColor = .controlTextColor
        }

        let font = field.font ?? NSFont.systemFont(ofSize: 12)
        let highlighted: NSAttributedString = isReplacement
            ? RegexSyntaxHighlighter.highlightReplacement(text, font: font, defaultColor: defaultColor)
            : RegexSyntaxHighlighter.highlight(text, font: font, defaultColor: defaultColor)

        if let fieldEditor = field.currentEditor() as? NSTextView, let storage = fieldEditor.textStorage {
            // フォーカス中: textStorage を編集中位置を崩さずに更新
            let selectedRanges = fieldEditor.selectedRanges
            let fullRange = NSRange(location: 0, length: storage.length)
            storage.beginEditing()
            storage.removeAttribute(.foregroundColor, range: fullRange)
            highlighted.enumerateAttributes(in: NSRange(location: 0, length: highlighted.length)) { attrs, range, _ in
                if let color = attrs[.foregroundColor], range.location + range.length <= storage.length {
                    storage.addAttribute(.foregroundColor, value: color, range: range)
                }
            }
            storage.endEditing()
            fieldEditor.selectedRanges = selectedRanges
        } else {
            // 非フォーカス時: cell の attributedStringValue を更新するだけで描画される
            field.attributedStringValue = highlighted
        }
    }

    /// 指定フィールドのカラーリングをクリア
    private func clearRegexSyntaxColoring(field: NSTextField) {
        if let fieldEditor = field.currentEditor() as? NSTextView, let storage = fieldEditor.textStorage,
           storage.length > 0 {
            let fullRange = NSRange(location: 0, length: storage.length)
            storage.beginEditing()
            storage.addAttribute(.foregroundColor, value: NSColor.controlTextColor, range: fullRange)
            storage.endEditing()
        } else {
            // 非フォーカス時は attributedStringValue を素のテキストに戻す
            let text = field.stringValue
            if !text.isEmpty {
                field.stringValue = text
            }
        }
    }

    private func updateReplaceRowVisibility(animated: Bool) {
        let targetHeight = isReplaceMode ? replaceRowHeight : 0

        if animated {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.15
                context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                replaceRowHeightConstraint.animator().constant = targetHeight
                barHeightConstraint.animator().constant = isReplaceMode
                    ? findRowHeight + replaceRowHeight + Self.verticalPadding * 3
                    : findRowHeight + Self.verticalPadding * 2
            }
        } else {
            replaceRowHeightConstraint.constant = targetHeight
            barHeightConstraint.constant = isReplaceMode
                ? findRowHeight + replaceRowHeight + Self.verticalPadding * 3
                : findRowHeight + Self.verticalPadding * 2
        }

        replaceRow.isHidden = !isReplaceMode
    }

    // MARK: - Private: Load Saved Options

    private func loadSavedOptions() {
        let defaults = UserDefaults.standard
        findEngine.options.caseSensitive = defaults.bool(forKey: UserDefaults.Keys.findCaseSensitive)
        findEngine.options.useRegex = defaults.bool(forKey: UserDefaults.Keys.findUseRegex)
        findEngine.options.wholeWord = defaults.bool(forKey: UserDefaults.Keys.findWholeWord)
        findEngine.options.wrapAround = defaults.bool(forKey: UserDefaults.Keys.findWrapAround)

        // 正規表現 ON なら Whole Word を強制 OFF
        if findEngine.options.useRegex {
            findEngine.options.wholeWord = false
        }

        caseSensitiveToggle.state = findEngine.options.caseSensitive ? .on : .off
        regexToggle.state = findEngine.options.useRegex ? .on : .off
        wholeWordToggle.state = findEngine.options.wholeWord ? .on : .off
        wholeWordToggle.isEnabled = !findEngine.options.useRegex
        wrapAroundToggle.state = findEngine.options.wrapAround ? .on : .off

        updateToggleAppearance(caseSensitiveToggle)
        updateToggleAppearance(regexToggle)
        updateToggleAppearance(wholeWordToggle)
        updateToggleAppearance(wrapAroundToggle)

        // Find Pasteboard から検索テキストを読み込み
        if let findString = NSPasteboard(name: .find).string(forType: .string) {
            searchField.stringValue = findString
        }
    }

    // MARK: - Private: Setup UI

    /// 入力欄を「1 行・横スクロール」にする。
    ///
    /// セルを独自クラス (FindSearchFieldCell / FindReplaceFieldCell) に差し替えると
    /// NSCell の既定値に戻り、スクロールしない欄になる。そのままだと欄より長い文字列は
    /// 見えない 2 行目以降へ折り返され、表示も編集もできない部分ができる。
    private static func makeSingleLineScrollable(_ field: NSTextField) {
        guard let cell = field.cell else { return }
        cell.wraps = false
        cell.isScrollable = true
        // usesSingleLineMode は立てない。立てると、編集していないときの文字の縦位置が
        // 独自の計算になり、背の高い欄 (大きなフォント) では文字が上へずれて枠からはみ出す。
        // 編集中 (フィールドエディタ) とも位置が食い違う。
    }

    private func setupFindRow() {
        findRow.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(findRow)

        // Search Field
        searchField.translatesAutoresizingMaskIntoConstraints = false
        searchField.placeholderString = "Search".localized
        searchField.delegate = self
        searchField.sendsSearchStringImmediately = true
        searchField.sendsWholeSearchString = false
        searchField.font = FindFieldFont.searchFont
        Self.makeSingleLineScrollable(searchField)
        (searchField as? FindSearchField)?.didBeginFieldEditing = { [weak self] in
            self?.recolorAfterBeginEditing()
        }
        // 複数行のペーストは改行を \n にして正規表現で探す
        (searchField.cell as? FindSearchFieldCell)?.multilinePasteHandler = { [weak self] text in
            self?.multilinePaste(of: text, isReplacement: false)
        }
        searchField.controlSize = .small
        searchField.wantsLayer = true
        searchField.target = self
        searchField.action = #selector(searchFieldAction(_:))
        findRow.addSubview(searchField)

        // Insert Pattern Button（検索フィールド右隣のポップアップ）
        insertPatternButton.translatesAutoresizingMaskIntoConstraints = false
        insertPatternButton.bezelStyle = .recessed
        insertPatternButton.isBordered = false
        insertPatternButton.image = NSImage(systemSymbolName: "list.bullet", accessibilityDescription: "Insert Pattern")
        insertPatternButton.imagePosition = .imageOnly
        insertPatternButton.controlSize = .small
        insertPatternButton.target = self
        insertPatternButton.action = #selector(showInsertPatternMenu(_:))
        insertPatternButton.toolTip = "Insert Pattern".localized
        insertPatternButton.setContentHuggingPriority(.required, for: .horizontal)
        findRow.addSubview(insertPatternButton)

        // Previous / Next Buttons
        for button in [leftArrowButton, rightArrowButton] {
            findRow.addSubview(button)
        }
        configureArrowButtons()

        // Match Count Label
        matchCountLabel.translatesAutoresizingMaskIntoConstraints = false
        matchCountLabel.font = NSFont.systemFont(ofSize: 11)
        matchCountLabel.textColor = .secondaryLabelColor
        matchCountLabel.alignment = .center
        matchCountLabel.setContentHuggingPriority(.defaultHigh, for: .horizontal)
        matchCountLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        findRow.addSubview(matchCountLabel)

        // Wrap Around Toggle（SF Symbol アイコン）
        configureToggle(wrapAroundToggle, title: "", action: #selector(toggleWrapAround(_:)), toolTip: "Wrap Around".localized)
        if let wrapImage = NSImage(systemSymbolName: "arrow.2.squarepath", accessibilityDescription: "Wrap Around") {
            let config = NSImage.SymbolConfiguration(pointSize: 10, weight: .medium)
            wrapAroundToggle.image = wrapImage.withSymbolConfiguration(config)
            wrapAroundToggle.imagePosition = .imageOnly
        }
        findRow.addSubview(wrapAroundToggle)

        // Case Sensitive Toggle
        configureToggle(caseSensitiveToggle, title: "Aa", action: #selector(toggleCaseSensitive(_:)), toolTip: "Match Case".localized)
        findRow.addSubview(caseSensitiveToggle)

        // Whole Word Toggle（正規表現の左隣）
        configureToggle(wholeWordToggle, title: "W", action: #selector(toggleWholeWord(_:)), toolTip: "Whole Word".localized)
        findRow.addSubview(wholeWordToggle)

        // Regex Toggle
        configureToggle(regexToggle, title: ".*", action: #selector(toggleRegex(_:)), toolTip: "Regular Expression".localized)
        findRow.addSubview(regexToggle)

        // Regex Help Button
        regexHelpButton.translatesAutoresizingMaskIntoConstraints = false
        regexHelpButton.bezelStyle = .helpButton
        // NSButton() のデフォルトタイトル "Button" が残っていると、macOS 15 では
        // helpButton ベゼルが「？」を描かずタイトルを円内に描画してしまい、潰れて
        // 別のグリフのように見える（macOS 26 ではタイトルを無視するため問題なし）。
        // タイトルを空にして「？」が正しく描画されるようにする。
        regexHelpButton.title = ""
        regexHelpButton.controlSize = .small
        regexHelpButton.target = self
        regexHelpButton.action = #selector(showRegexHelp(_:))
        regexHelpButton.toolTip = "Regular Expression Help".localized
        regexHelpButton.setContentHuggingPriority(.defaultHigh, for: .horizontal)
        findRow.addSubview(regexHelpButton)

        // Done Button
        configureButton(doneButton, title: "Done".localized, action: #selector(closeFindBar(_:)), toolTip: nil)
        doneButton.setContentHuggingPriority(.required, for: .horizontal)
        findRow.addSubview(doneButton)
    }

    private func setupReplaceRow() {
        replaceRow.translatesAutoresizingMaskIntoConstraints = false
        replaceRow.isHidden = true
        view.addSubview(replaceRow)

        // Replace Field
        replaceField.translatesAutoresizingMaskIntoConstraints = false
        replaceField.placeholderString = "Replace".localized
        replaceField.delegate = self
        replaceField.font = FindFieldFont.replaceFont
        Self.makeSingleLineScrollable(replaceField)
        (replaceField as? FindReplaceField)?.didBeginFieldEditing = { [weak self] in
            self?.recolorAfterBeginEditing()
        }
        // 複数行のペーストは改行を \n にして正規表現の置換文字列にする
        (replaceField.cell as? FindReplaceFieldCell)?.multilinePasteHandler = { [weak self] text in
            self?.multilinePaste(of: text, isReplacement: true)
        }
        replaceField.controlSize = .small
        replaceRow.addSubview(replaceField)

        // Replace Button
        configureButton(replaceButton, title: "Replace".localized, action: #selector(replaceOne(_:)), toolTip: nil)
        replaceRow.addSubview(replaceButton)

        // Replace In Selection Button（「すべて」の左隣）
        configureButton(replaceInSelectionButton, title: "Selection".localized, action: #selector(replaceAllInSelection(_:)), toolTip: "Replace All in Selection".localized)
        replaceRow.addSubview(replaceInSelectionButton)

        // Replace All Button
        configureButton(replaceAllButton, title: "All".localized, action: #selector(replaceAll(_:)), toolTip: "Replace All".localized)
        replaceRow.addSubview(replaceAllButton)

        // 書類側の選択範囲に応じて「選択域」ボタンの有効/無効を切り替える。
        // 検索/置換フィールドのフィールドエディタからも通知が飛ぶが、
        // ハンドラは現在のテキストビューを見直すだけなので実害はない。
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleTextViewDidChangeSelection(_:)),
            name: NSTextView.didChangeSelectionNotification,
            object: nil
        )
        updateReplaceInSelectionEnabled()
    }

    private func setupLayout() {
        // Bar height constraint
        barHeightConstraint = view.heightAnchor.constraint(equalToConstant: findRowHeight + Self.verticalPadding * 2)
        barHeightConstraint.isActive = true

        // Bottom separator
        let separator = NSBox()
        separator.boxType = .separator
        separator.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(separator)

        // Find Row constraints
        NSLayoutConstraint.activate([
            findRow.topAnchor.constraint(equalTo: view.topAnchor, constant: Self.verticalPadding),
            findRow.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 8),
            findRow.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -8),
        ])
        findRowHeightConstraint = findRow.heightAnchor.constraint(equalToConstant: findRowHeight)
        findRowHeightConstraint.isActive = true
        // 入力欄の高さは applyFieldFonts() が必要なときだけ有効にする
        searchFieldHeightConstraint = searchField.heightAnchor.constraint(equalToConstant: 0)
        replaceFieldHeightConstraint = replaceField.heightAnchor.constraint(equalToConstant: 0)

        // Find Row internal layout
        // searchField は伸縮可能（hugging を低く、compression を低めに設定）
        searchField.setContentHuggingPriority(.defaultLow, for: .horizontal)
        searchField.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        // matchCountLabel も縮小を許可
        matchCountLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        NSLayoutConstraint.activate([
            searchField.leadingAnchor.constraint(equalTo: findRow.leadingAnchor),
            searchField.centerYAnchor.constraint(equalTo: findRow.centerYAnchor),
            searchField.widthAnchor.constraint(greaterThanOrEqualToConstant: 80),

            insertPatternButton.leadingAnchor.constraint(equalTo: searchField.trailingAnchor, constant: 2),
            insertPatternButton.centerYAnchor.constraint(equalTo: findRow.centerYAnchor),
            insertPatternButton.widthAnchor.constraint(equalToConstant: 20),

            leftArrowButton.leadingAnchor.constraint(equalTo: insertPatternButton.trailingAnchor, constant: 2),
            leftArrowButton.centerYAnchor.constraint(equalTo: findRow.centerYAnchor),
            leftArrowButton.widthAnchor.constraint(equalToConstant: 24),

            rightArrowButton.leadingAnchor.constraint(equalTo: leftArrowButton.trailingAnchor, constant: 2),
            rightArrowButton.centerYAnchor.constraint(equalTo: findRow.centerYAnchor),
            rightArrowButton.widthAnchor.constraint(equalToConstant: 24),

            matchCountLabel.leadingAnchor.constraint(equalTo: rightArrowButton.trailingAnchor, constant: 6),
            matchCountLabel.centerYAnchor.constraint(equalTo: findRow.centerYAnchor),
            matchCountLabel.widthAnchor.constraint(greaterThanOrEqualToConstant: 30),

            wrapAroundToggle.leadingAnchor.constraint(equalTo: matchCountLabel.trailingAnchor, constant: 6),
            wrapAroundToggle.centerYAnchor.constraint(equalTo: findRow.centerYAnchor),

            caseSensitiveToggle.leadingAnchor.constraint(equalTo: wrapAroundToggle.trailingAnchor, constant: 2),
            caseSensitiveToggle.centerYAnchor.constraint(equalTo: findRow.centerYAnchor),

            wholeWordToggle.leadingAnchor.constraint(equalTo: caseSensitiveToggle.trailingAnchor, constant: 2),
            wholeWordToggle.centerYAnchor.constraint(equalTo: findRow.centerYAnchor),

            regexToggle.leadingAnchor.constraint(equalTo: wholeWordToggle.trailingAnchor, constant: 2),
            regexToggle.centerYAnchor.constraint(equalTo: findRow.centerYAnchor),

            regexHelpButton.leadingAnchor.constraint(equalTo: regexToggle.trailingAnchor, constant: 2),
            regexHelpButton.centerYAnchor.constraint(equalTo: findRow.centerYAnchor),

            doneButton.leadingAnchor.constraint(greaterThanOrEqualTo: regexHelpButton.trailingAnchor, constant: 6),
            doneButton.trailingAnchor.constraint(equalTo: findRow.trailingAnchor),
            doneButton.centerYAnchor.constraint(equalTo: findRow.centerYAnchor),
        ])

        // Search field flexible width（右側要素に押されて縮む）
        let searchFieldTrailing = searchField.trailingAnchor.constraint(equalTo: insertPatternButton.leadingAnchor, constant: -2)
        searchFieldTrailing.priority = .defaultHigh
        searchFieldTrailing.isActive = true

        // doneButton を regexHelpButton にできるだけ近づけることで、
        // 余剰スペースを searchField 側に回す（バー拡大時にフィールドが広がらない問題を防止）
        let doneButtonCompact = doneButton.leadingAnchor.constraint(equalTo: regexHelpButton.trailingAnchor, constant: 6)
        doneButtonCompact.priority = .defaultHigh
        doneButtonCompact.isActive = true

        // Replace Row constraints
        replaceRowHeightConstraint = replaceRow.heightAnchor.constraint(equalToConstant: 0)
        replaceRowHeightConstraint.isActive = true

        NSLayoutConstraint.activate([
            replaceRow.topAnchor.constraint(equalTo: findRow.bottomAnchor, constant: Self.verticalPadding),
            replaceRow.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 8),
            replaceRow.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -8),
        ])

        // Replace Row internal layout
        replaceField.setContentHuggingPriority(.defaultLow, for: .horizontal)
        replaceField.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        replaceFieldLeadingConstraint = replaceField.leadingAnchor.constraint(equalTo: replaceRow.leadingAnchor)
        NSLayoutConstraint.activate([
            replaceFieldLeadingConstraint,
            replaceField.centerYAnchor.constraint(equalTo: replaceRow.centerYAnchor),

            replaceButton.trailingAnchor.constraint(equalTo: replaceInSelectionButton.leadingAnchor, constant: -4),
            replaceButton.centerYAnchor.constraint(equalTo: replaceRow.centerYAnchor),

            replaceInSelectionButton.trailingAnchor.constraint(equalTo: replaceAllButton.leadingAnchor, constant: -4),
            replaceInSelectionButton.centerYAnchor.constraint(equalTo: replaceRow.centerYAnchor),

            replaceAllButton.trailingAnchor.constraint(equalTo: replaceRow.trailingAnchor),
            replaceAllButton.centerYAnchor.constraint(equalTo: replaceRow.centerYAnchor),

            replaceField.trailingAnchor.constraint(equalTo: replaceButton.leadingAnchor, constant: -4),
        ])

        // Separator constraints
        NSLayoutConstraint.activate([
            separator.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            separator.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            separator.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])

        applyFieldFonts()
    }

    // MARK: - Private: Field Font

    /// 検索欄・置換欄にフォント設定を反映し、行の高さを文字に合わせる。
    ///
    /// 入力欄 (controlSize = .small) の標準の高さは文字サイズによらず一定なので、
    /// 大きな文字を選ぶと上下が切れる。収まらないときだけ入力欄に高さの制約を掛け、
    /// 行とバー全体をそのぶん広げる。標準のフォントでは制約を掛けず、従来の見た目のまま。
    private func applyFieldFonts() {
        appliedFieldFontSignature = FindFieldFont.signature
        let isCustomized = FindFieldFont.isCustomized

        func fit(_ field: NSTextField, font: NSFont, constraint: NSLayoutConstraint) -> CGFloat {
            field.font = font
            // 編集中はフィールドエディタが表示を受け持っている
            (field.currentEditor() as? NSTextView)?.font = font

            constraint.isActive = false
            field.invalidateIntrinsicContentSize()
            let intrinsic = field.intrinsicContentSize.height
            let standardHeight = intrinsic > 0 ? intrinsic : 22
            guard isCustomized else { return standardHeight }

            let lineHeight = ceil(NSLayoutManager().defaultLineHeight(for: font))
            // 置換欄 (NSTextFieldCell) は枠の内側を上下 4pt ずつ空けて文字を置く
            let neededHeight = lineHeight + 8
            guard neededHeight > standardHeight else { return standardHeight }
            constraint.constant = neededHeight
            constraint.isActive = true
            return neededHeight
        }

        let searchHeight = fit(searchField, font: FindFieldFont.searchFont,
                               constraint: searchFieldHeightConstraint)
        let replaceHeight = fit(replaceField, font: FindFieldFont.replaceFont,
                                constraint: replaceFieldHeightConstraint)

        // 検索欄は高さを広げただけでは枠も文字位置も小さいままなので、セル側で描く
        let drawsScaledBezel = searchFieldHeightConstraint.isActive
        if let cell = searchField.cell as? FindSearchFieldCell {
            cell.scaledPlaceholder = "Search".localized
            cell.drawsScaledBezel = drawsScaledBezel
        }
        // 自前描画のあいだは標準のプレースホルダを出さない (FindSearchFieldCell 参照)
        searchField.placeholderString = drawsScaledBezel ? "" : "Search".localized
        searchField.needsDisplay = true

        findRowHeight = max(Self.minimumRowHeight, searchHeight + Self.fieldVerticalMargin)
        replaceRowHeight = max(Self.minimumRowHeight, replaceHeight + Self.fieldVerticalMargin)
        findRowHeightConstraint.constant = findRowHeight
        updateReplaceRowVisibility(animated: false)

        // 色付け済みの文字列は古いフォントを抱えているので作り直す
        updateSearchFieldAppearance()
    }

    @objc private func handleUserDefaultsDidChange(_ notification: Notification) {
        // UserDefaults の通知は書き込んだスレッドで届く
        guard Thread.isMainThread else {
            DispatchQueue.main.async { [weak self] in
                self?.handleUserDefaultsDidChange(notification)
            }
            return
        }
        guard isViewLoaded, appliedFieldFontSignature != FindFieldFont.signature else { return }
        applyFieldFonts()
    }

    // MARK: - Private: Search Field Menu

    private func setupSearchFieldMenu() {
        let menu = NSMenu()

        // Replace Mode toggle (top item)
        let replaceTitle = isReplaceMode
            ? "Hide Replace".localized
            : "Replace".localized
        let replaceItem = NSMenuItem(title: replaceTitle, action: #selector(toggleReplaceMode(_:)), keyEquivalent: "")
        replaceItem.image = NSImage(systemSymbolName: "arrow.right.square", accessibilityDescription: "Replace")
        replaceItem.target = self
        menu.addItem(replaceItem)

        menu.addItem(.separator())

        // Recent Searches section (custom: find/replace pairs)
        let recentEntries = historyManager.recentSearchEntries
        if recentEntries.isEmpty {
            let noRecentsItem = NSMenuItem(title: "No Recent Searches".localized, action: nil, keyEquivalent: "")
            noRecentsItem.isEnabled = false
            menu.addItem(noRecentsItem)
        } else {
            for entry in recentEntries {
                let title = Self.searchEntryMenuTitle(searchText: entry.searchText, replaceText: entry.replaceText)
                let item = NSMenuItem(title: "", action: #selector(loadRecentSearchEntry(_:)), keyEquivalent: "")
                item.attributedTitle = title
                item.target = self
                item.representedObject = entry
                menu.addItem(item)
            }

            menu.addItem(.separator())
            let clearItem = NSMenuItem(title: "Clear Recent Searches".localized, action: #selector(clearRecentSearchEntries(_:)), keyEquivalent: "")
            clearItem.image = NSImage(systemSymbolName: "trash", accessibilityDescription: "Clear")
            clearItem.target = self
            menu.addItem(clearItem)
        }

        // Saved Patterns section
        let savedPatterns = historyManager.savedPatterns
        if !savedPatterns.isEmpty {
            menu.addItem(.separator())

            for pattern in savedPatterns {
                let item = NSMenuItem(title: pattern.name, action: #selector(loadSavedPattern(_:)), keyEquivalent: "")
                item.target = self
                item.representedObject = pattern
                // ToolTip に検索・置換文字列を表示
                if pattern.replaceText.isEmpty {
                    item.toolTip = pattern.searchText
                } else {
                    item.toolTip = "\(pattern.searchText) → \(pattern.replaceText)"
                }
                // 削除は Option クリック（loadSavedPattern 側で処理）
                menu.addItem(item)
            }
        }

        // Save Current Pattern
        menu.addItem(.separator())
        let saveItem = NSMenuItem(title: "Save Current Pattern…".localized, action: #selector(saveCurrentPattern(_:)), keyEquivalent: "")
        saveItem.image = NSImage(systemSymbolName: "square.and.arrow.down", accessibilityDescription: "Save")
        saveItem.target = self
        menu.addItem(saveItem)

        searchField.searchMenuTemplate = menu
    }

    /// Recent Search / Saved Pattern メニュー項目のタイトルを生成
    /// replaceText が空の場合は searchText のみ、そうでなければ "searchText → replaceText" 形式
    private static func searchEntryMenuTitle(searchText: String, replaceText: String) -> NSAttributedString {
        if replaceText.isEmpty {
            return NSAttributedString(string: searchText)
        }
        let full = "\(searchText) → \(replaceText)"
        let attr = NSMutableAttributedString(string: full)
        // "→ replaceText" 部分をグレーで表示
        let arrowRange = (full as NSString).range(of: " → \(replaceText)")
        if arrowRange.location != NSNotFound {
            attr.addAttribute(.foregroundColor, value: NSColor.secondaryLabelColor, range: arrowRange)
        }
        return attr
    }

    // MARK: - Private: Button Configuration

    /// 前・次の矢印のボタンを、本文の進む向きに合わせる。
    private func configureArrowButtons() {
        let previousButton = isVerticalLayout ? rightArrowButton : leftArrowButton
        let nextButton = isVerticalLayout ? leftArrowButton : rightArrowButton
        let leftImage = NSImage(systemSymbolName: "chevron.left", accessibilityDescription: isVerticalLayout ? "Next" : "Previous")!
        let rightImage = NSImage(systemSymbolName: "chevron.right", accessibilityDescription: isVerticalLayout ? "Previous" : "Next")!
        configureButton(previousButton, image: isVerticalLayout ? rightImage : leftImage, action: #selector(findPrevious(_:)), toolTip: "Find Previous (Shift+Enter)".localized)
        configureButton(nextButton, image: isVerticalLayout ? leftImage : rightImage, action: #selector(findNext(_:)), toolTip: "Find Next (Enter)".localized)
    }

    private func configureButton(_ button: NSButton, image: NSImage? = nil, title: String? = nil, action: Selector, toolTip: String?) {
        button.translatesAutoresizingMaskIntoConstraints = false
        button.bezelStyle = .recessed
        button.controlSize = .small
        button.target = self
        button.action = action
        button.toolTip = toolTip
        button.setContentHuggingPriority(.defaultHigh, for: .horizontal)

        if let image = image {
            button.image = image
            button.imagePosition = .imageOnly
            let config = NSImage.SymbolConfiguration(pointSize: 10, weight: .medium)
            button.image = image.withSymbolConfiguration(config)
        }
        if let title = title {
            button.title = title
            button.font = NSFont.systemFont(ofSize: 11)
        }
    }

    private func configureToggle(_ button: NSButton, title: String, action: Selector, toolTip: String) {
        button.translatesAutoresizingMaskIntoConstraints = false
        button.setButtonType(.toggle)
        button.bezelStyle = .toolbar
        button.controlSize = .small
        button.title = title
        button.font = NSFont.monospacedSystemFont(ofSize: 11, weight: .medium)
        button.target = self
        button.action = action
        button.toolTip = toolTip
        button.isBordered = true
        button.wantsLayer = true
        button.setContentHuggingPriority(.defaultHigh, for: .horizontal)
        updateToggleAppearance(button)
    }

    /// トグルボタンの見た目を ON/OFF 状態に合わせて更新
    private func updateToggleAppearance(_ button: NSButton) {
        button.wantsLayer = true
        button.layer?.cornerRadius = 4

        if button.state == .on {
            button.contentTintColor = .controlAccentColor
            button.layer?.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(0.18).cgColor
        } else {
            button.contentTintColor = .secondaryLabelColor
            button.layer?.backgroundColor = nil
        }
    }
}

// MARK: - Regex Help Presenter

/// 正規表現ヘルプパネルを表示するヘルパー。FindBar・マルチ検索パネルなど
/// 複数の場所から共通で使う。同じパネルを再利用する。
enum RegexHelpPresenter {
    private static var panel: NSPanel?

    static func show() {
        // 既にヘルプウィンドウが開いていたら前面に持ってくる
        if let existing = panel, existing.isVisible {
            existing.makeKeyAndOrderFront(nil)
            return
        }

        guard let helpURL = Bundle.main.url(forResource: "RegExpHelp", withExtension: "rtf"),
              let rtfData = try? Data(contentsOf: helpURL),
              let loaded = NSAttributedString(rtf: rtfData, documentAttributes: nil)
        else {
            NSSound.beep()
            return
        }

        // 表のヘッダーセルはライトモード向けの薄グレー背景で作られており、
        // usesAdaptiveColorMappingForDarkAppearance でも NSTextBlock の背景色までは
        // 反転されずダークモードで文字が読めなくなる。ヘッダーの背景色・文字色を
        // アピアランス対応の動的カラーへ差し替えて補正する。
        let attributedString = NSMutableAttributedString(attributedString: loaded)
        adaptTableHeaderColorsForDarkMode(attributedString)

        let p = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 520, height: 600),
            styleMask: [.titled, .closable, .resizable, .utilityWindow],
            backing: .buffered,
            defer: true
        )
        p.title = "Regular Expression Help".localized
        p.isFloatingPanel = true
        p.becomesKeyOnlyIfNeeded = true
        p.isReleasedWhenClosed = false
        p.minSize = NSSize(width: 360, height: 300)

        let scrollView = NSScrollView(frame: p.contentView!.bounds)
        scrollView.autoresizingMask = [.width, .height]
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false

        let textView = NSTextView(frame: scrollView.contentView.bounds)
        textView.isEditable = false
        textView.isSelectable = true
        textView.autoresizingMask = [.width]
        textView.textContainerInset = NSSize(width: 12, height: 12)
        // RTF 内の固定色（黒など）はダークモードの暗い背景で読めなくなるため、
        // ドキュメントの色をアピアランスに合わせて自動マッピングさせる。
        textView.usesAdaptiveColorMappingForDarkAppearance = true
        textView.textStorage?.setAttributedString(attributedString)

        scrollView.documentView = textView
        p.contentView = scrollView

        p.center()
        p.makeKeyAndOrderFront(nil)

        panel = p
    }

    /// 表のヘッダーセル（薄グレー背景＋濃グレー文字）を、ライト/ダーク両対応の
    /// 動的カラーへ差し替える。動的カラーは usesAdaptiveColorMappingForDarkAppearance の
    /// 自動マッピング対象外として保持されるため、両アピアランスで意図通りに表示される。
    private static func adaptTableHeaderColorsForDarkMode(_ string: NSMutableAttributedString) {
        let fullRange = NSRange(location: 0, length: string.length)

        // ヘッダーセル背景: ライトでは元の薄グレー、ダークでは濃グレー
        let headerBackground = NSColor(name: "regexHelpHeaderBackground") { appearance in
            appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
                ? NSColor(white: 0.22, alpha: 1.0)
                : NSColor(white: 240.0 / 255.0, alpha: 1.0)
        }
        // ヘッダー文字: ライトでは濃グレー、ダークでは明るいグレー
        let headerText = NSColor(name: "regexHelpHeaderText") { appearance in
            appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
                ? NSColor(white: 0.92, alpha: 1.0)
                : NSColor(white: 50.0 / 255.0, alpha: 1.0)
        }

        func averageBrightness(_ color: NSColor) -> CGFloat {
            guard let c = color.usingColorSpace(.deviceRGB) else { return 0 }
            return (c.redComponent + c.greenComponent + c.blueComponent) / 3.0
        }

        string.enumerateAttribute(.paragraphStyle, in: fullRange, options: []) { value, range, _ in
            guard let style = value as? NSParagraphStyle else { return }
            // 薄い背景色を持つテキストブロック＝表のヘッダーセルとみなす
            let headerBlocks = style.textBlocks.filter { block in
                guard let bg = block.backgroundColor else { return false }
                return averageBrightness(bg) > 0.7
            }
            guard !headerBlocks.isEmpty else { return }

            for block in headerBlocks {
                block.backgroundColor = headerBackground
            }
            string.addAttribute(.foregroundColor, value: headerText, range: range)
        }
    }
}

// MARK: - 検索／置換フィールドのペースト処理

/// 検索・置換フィールド用のフィールドエディタ。
///
/// 標準のフィールドエディタは、ペーストされた文字列に含まれる改行をスペースへ
/// 置き換える。行を丸ごとコピーした文字列 (末尾に改行が付く) をペーストすると
/// 末尾に見えないスペースが残り、検索が一致しなくなる。
/// ここではペースト時に前後の改行を取り除く。途中に改行があれば
/// `multilinePasteHandler` で正規表現 (改行は `\n`) に変換する。
final class FindFieldEditor: LiteralSearchTextView {

    /// 選択範囲の属性。文字色の上書きは常に外す。
    ///
    /// 既定値には文字色 (selectedTextColor) が入っており、選択した部分だけ
    /// 正規表現のカラーリングが消えてモノクロになる。Tab で欄を移ると全選択になるので、
    /// 欄を移っただけで色が消えたように見える。背景色だけを残す。
    override var selectedTextAttributes: [NSAttributedString.Key: Any] {
        get { super.selectedTextAttributes }
        set {
            var attributes = newValue
            attributes.removeValue(forKey: .foregroundColor)
            super.selectedTextAttributes = attributes
        }
    }

    /// 途中に改行を含む文字列をペーストした結果。
    struct MultilinePaste {
        /// 挿入する文字列。
        let text: String
        /// 欄に残る文字列 (選択範囲の前と後) の変換。nil ならそのまま残す。
        let convertExisting: (@MainActor (String) -> String)?
    }

    /// 途中に改行を含む文字列がペーストされたときに呼ばれ、挿入する内容を返す。
    /// 渡すのは前後の改行を取り除いた文字列。nil なら途中の改行をスペースにする。
    var multilinePasteHandler: ((String) -> MultilinePaste?)?

    /// ペースト文字列を検索フィールド向けに整える。
    /// 前後の改行は捨て、途中の改行 (CRLF は 1 つとして) はスペースにする。
    static func sanitizedForFindField(_ string: String) -> String {
        let trimmed = string.trimmingCharacters(in: .newlines)
        guard trimmed.rangeOfCharacter(from: .newlines) != nil else { return trimmed }
        return trimmed
            .replacingOccurrences(of: "\r\n", with: "\n")
            .components(separatedBy: .newlines)
            .joined(separator: " ")
    }

    override func paste(_ sender: Any?) {
        guard let string = NSPasteboard.general.string(forType: .string),
              string.rangeOfCharacter(from: .newlines) != nil else {
            super.paste(sender)
            return
        }
        let trimmed = string.trimmingCharacters(in: .newlines)
        if trimmed.rangeOfCharacter(from: .newlines) != nil,
           let paste = multilinePasteHandler?(trimmed) {
            insert(paste)
            return
        }
        insertText(Self.sanitizedForFindField(string), replacementRange: selectedRange())
    }

    private func insert(_ paste: MultilinePaste) {
        let selection = selectedRange()
        guard let convert = paste.convertExisting else {
            insertText(paste.text, replacementRange: selection)
            return
        }
        // 取り消しが 1 回で済むよう、前後の文字列ごと 1 度に差し替える
        let current = string as NSString
        let head = convert(current.substring(to: selection.location)) + paste.text
        let tail = convert(current.substring(from: NSMaxRange(selection)))
        insertText(head + tail, replacementRange: NSRange(location: 0, length: current.length))
        setSelectedRange(NSRange(location: (head as NSString).length, length: 0))
    }

    // 検索欄が大きなフォントのとき、プレースホルダはこのエディタの下でセルが描いている
    // (FindSearchFieldCell.scaledPlaceholder)。空かどうかが変わるたびにセルを描き直させる。
    // 日本語入力の変換中 (marked text) は controlTextDidChange が来ないので、
    // 文字が入る経路をここで直接押さえる。

    override func setMarkedText(_ string: Any, selectedRange: NSRange, replacementRange: NSRange) {
        super.setMarkedText(string, selectedRange: selectedRange, replacementRange: replacementRange)
        redrawOwningField()
    }

    override func unmarkText() {
        super.unmarkText()
        redrawOwningField()
    }

    override func didChangeText() {
        super.didChangeText()
        redrawOwningField()
    }

    /// 編集中のフィールド (フィールドエディタの delegate) を描き直す。
    private func redrawOwningField() {
        (delegate as? NSView)?.needsDisplay = true
    }
}

/// `FindFieldEditor` を 1 つ生成して使い回すためのホルダー。
private final class FindFieldEditorProvider {
    private lazy var editor: FindFieldEditor = {
        let editor = FindFieldEditor(frame: .zero)
        editor.isFieldEditor = true
        // 既定値を setter に通して、選択中の文字色の上書きを外す
        editor.selectedTextAttributes = editor.selectedTextAttributes
        editor.disableAutomaticSubstitutionsForSearchField()
        return editor
    }()

    func fieldEditor() -> NSTextView { editor }

    var multilinePasteHandler: ((String) -> FindFieldEditor.MultilinePaste?)? {
        get { editor.multilinePasteHandler }
        set { editor.multilinePasteHandler = newValue }
    }
}

/// 検索・置換の欄に使うテキストビュー。自動置換 (スマート引用符・スマートダッシュ・
/// テキスト置換・スペルの自動修正) を常にオフに固定する。
///
/// 欄に入れた文字はそのまま検索・置換に使われるべきなので、この欄では自動置換は
/// 働かない。編集メニューの「自動置換」はフォーカスのあるテキストビューに届くので、
/// 欄にカーソルがある間は 4 項目をチェックなしのグレーアウトで見せ、
/// トグルも setter も受け付けない。書類の設定は、書類にカーソルを置いて切り替える。
/// XIB (マルチファイル検索) からはモジュール指定なしで参照するので @objc 名を固定する。
@objc(LiteralSearchTextView)
class LiteralSearchTextView: NSTextView {

    override var isAutomaticQuoteSubstitutionEnabled: Bool {
        get { super.isAutomaticQuoteSubstitutionEnabled }
        set { super.isAutomaticQuoteSubstitutionEnabled = false }
    }

    override var isAutomaticDashSubstitutionEnabled: Bool {
        get { super.isAutomaticDashSubstitutionEnabled }
        set { super.isAutomaticDashSubstitutionEnabled = false }
    }

    override var isAutomaticTextReplacementEnabled: Bool {
        get { super.isAutomaticTextReplacementEnabled }
        set { super.isAutomaticTextReplacementEnabled = false }
    }

    override var isAutomaticSpellingCorrectionEnabled: Bool {
        get { super.isAutomaticSpellingCorrectionEnabled }
        set { super.isAutomaticSpellingCorrectionEnabled = false }
    }

    private static let lockedActions: Set<Selector> = [
        #selector(NSTextView.toggleAutomaticQuoteSubstitution(_:)),
        #selector(NSTextView.toggleAutomaticDashSubstitution(_:)),
        #selector(NSTextView.toggleAutomaticTextReplacement(_:)),
        #selector(NSTextView.toggleAutomaticSpellingCorrection(_:)),
    ]

    override func toggleAutomaticQuoteSubstitution(_ sender: Any?) {}
    override func toggleAutomaticDashSubstitution(_ sender: Any?) {}
    override func toggleAutomaticTextReplacement(_ sender: Any?) {}
    override func toggleAutomaticSpellingCorrection(_ sender: Any?) {}

    override func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        guard let action = menuItem.action, Self.lockedActions.contains(action) else {
            return super.validateMenuItem(menuItem)
        }
        menuItem.state = .off
        return false
    }

    override func validateUserInterfaceItem(_ item: NSValidatedUserInterfaceItem) -> Bool {
        guard let action = item.action, Self.lockedActions.contains(action) else {
            return super.validateUserInterfaceItem(item)
        }
        (item as? NSMenuItem)?.state = .off
        return false
    }
}

extension NSTextView {
    /// 検索・置換の欄として使うテキストビューの自動置換をすべて切る。
    ///
    /// 何も指定しない NSTextView は、スマート引用符とスマートダッシュの初期値を
    /// システム設定 (キーボード > テキスト入力) から引き継ぐ。編集メニューの
    /// 「自動置換」は書類のテキストビューしか切り替えないので、そちらをオフにしていても
    /// 検索・置換の欄では " が “ ” に化けてしまう。欄に入れた文字はそのまま
    /// 検索・置換に使われるべきなので、設定に関わらず常に切る。
    func disableAutomaticSubstitutionsForSearchField() {
        isAutomaticQuoteSubstitutionEnabled = false
        isAutomaticDashSubstitutionEnabled = false
        isAutomaticTextReplacementEnabled = false
        isAutomaticSpellingCorrectionEnabled = false
    }
}

/// ペースト時に前後の改行を取り除く検索フィールド。
final class FindSearchField: NSSearchField {
    override class var cellClass: AnyClass? {
        get { FindSearchFieldCell.self }
        set { }
    }

    /// 編集を始めた (フィールドエディタが付いた) 直後に呼ばれる。
    var didBeginFieldEditing: (() -> Void)?

    override func becomeFirstResponder() -> Bool {
        let accepted = super.becomeFirstResponder()
        if accepted { didBeginFieldEditing?() }
        return accepted
    }
}

final class FindSearchFieldCell: NSSearchFieldCell {
    private let editorProvider = FindFieldEditorProvider()

    /// 途中に改行を含む文字列がペーストされたときの処理 (`FindFieldEditor` 参照)。
    var multilinePasteHandler: ((String) -> FindFieldEditor.MultilinePaste?)? {
        get { editorProvider.multilinePasteHandler }
        set { editorProvider.multilinePasteHandler = newValue }
    }

    /// 枠と文字を自前で描くか。標準の高さに収まらないフォントのときに立てる。
    ///
    /// NSSearchFieldCell は枠も文字の縦位置もコントロールサイズで決め打ちしており、
    /// フィールドを高くしても枠は小さいまま、大きな文字だけが上にはみ出す。
    /// searchTextRect を直しても標準の描画は文字位置に使わないため、
    /// 文字まで含めてこちらで描く。標準のフォントでは立てず、OS の描画に任せる。
    var drawsScaledBezel = false {
        didSet {
            guard drawsScaledBezel != oldValue else { return }
            controlView?.needsDisplay = true
        }
    }

    /// 自前で描くときのプレースホルダ。
    ///
    /// 標準のプレースホルダは編集中にフィールドエディタの中へ描かれるが、その縦位置も
    /// コントロールサイズ決め打ちで、大きな文字では上が切れる。自前描画のあいだは
    /// 標準のほうを空文字にして (nil だと OS 既定の "Search" が出る)、こちらを描く。
    var scaledPlaceholder = ""

    private var textLineHeight: CGFloat {
        ceil(NSLayoutManager().defaultLineHeight(for: font ?? NSFont.systemFont(ofSize: 13)))
    }

    private func bezelPath(forBounds rect: NSRect) -> NSBezierPath {
        let bezel = rect.insetBy(dx: 0.5, dy: 0.5)
        let radius = min(bezel.height / 2, 10)
        return NSBezierPath(roundedRect: bezel, xRadius: radius, yRadius: radius)
    }

    /// 文字の矩形。フィールドエディタの位置にも使われるので、編集中の文字も
    /// ここで決めた位置に出る。
    override func searchTextRect(forBounds rect: NSRect) -> NSRect {
        var textRect = super.searchTextRect(forBounds: rect)
        guard drawsScaledBezel else { return textRect }
        let height = min(textLineHeight, rect.height)
        textRect.origin.y = rect.minY + floor((rect.height - height) / 2)
        textRect.size.height = height
        return textRect
    }

    override func draw(withFrame cellFrame: NSRect, in controlView: NSView) {
        guard drawsScaledBezel else {
            super.draw(withFrame: cellFrame, in: controlView)
            return
        }
        let path = bezelPath(forBounds: cellFrame)
        NSColor.textBackgroundColor.setFill()
        path.fill()
        NSColor.tertiaryLabelColor.setStroke()
        path.lineWidth = 1
        path.stroke()
        drawInterior(withFrame: cellFrame, in: controlView)
    }

    override func drawInterior(withFrame cellFrame: NSRect, in controlView: NSView) {
        guard drawsScaledBezel else {
            super.drawInterior(withFrame: cellFrame, in: controlView)
            return
        }
        searchButtonCell?.draw(withFrame: searchButtonRect(forBounds: cellFrame), in: controlView)
        if !stringValue.isEmpty {
            cancelButtonCell?.draw(withFrame: cancelButtonRect(forBounds: cellFrame), in: controlView)
        }
        let placeholder = NSAttributedString(string: scaledPlaceholder, attributes: [
            .font: font ?? NSFont.systemFont(ofSize: 13),
            .foregroundColor: NSColor.placeholderTextColor,
        ])
        let text: NSAttributedString
        if let editor = (controlView as? NSControl)?.currentEditor() {
            // 編集中の文字はフィールドエディタが描く。空のあいだのプレースホルダだけ
            // こちらで描く (フィールドエディタは背景を塗らないので下に透けて見える)。
            guard editor.string.isEmpty else { return }
            text = placeholder
        } else if attributedStringValue.length > 0 {
            text = attributedStringValue
        } else {
            text = placeholder
        }
        // 欄より長い文字列は折り返さず、先頭から入るぶんだけ見せる (標準の検索欄と同じ)
        let clipped = NSMutableAttributedString(attributedString: text)
        let paragraphStyle = NSMutableParagraphStyle()
        paragraphStyle.lineBreakMode = .byClipping
        clipped.addAttribute(.paragraphStyle, value: paragraphStyle,
                             range: NSRange(location: 0, length: clipped.length))
        let textRect = searchTextRect(forBounds: cellFrame)
        NSGraphicsContext.saveGraphicsState()
        textRect.clip()
        clipped.draw(with: textRect, options: [.usesLineFragmentOrigin])
        NSGraphicsContext.restoreGraphicsState()
    }

    override func drawFocusRingMask(withFrame cellFrame: NSRect, in controlView: NSView) {
        guard drawsScaledBezel else {
            super.drawFocusRingMask(withFrame: cellFrame, in: controlView)
            return
        }
        bezelPath(forBounds: cellFrame).fill()
    }

    override func focusRingMaskBounds(forFrame cellFrame: NSRect, in controlView: NSView) -> NSRect {
        drawsScaledBezel ? cellFrame : super.focusRingMaskBounds(forFrame: cellFrame, in: controlView)
    }

    override func fieldEditor(for controlView: NSView) -> NSTextView? {
        editorProvider.fieldEditor()
    }
}

/// ペースト時に前後の改行を取り除く置換フィールド。
final class FindReplaceField: NSTextField {
    override class var cellClass: AnyClass? {
        get { FindReplaceFieldCell.self }
        set { }
    }

    /// 編集を始めた (フィールドエディタが付いた) 直後に呼ばれる。
    var didBeginFieldEditing: (() -> Void)?

    override func becomeFirstResponder() -> Bool {
        let accepted = super.becomeFirstResponder()
        if accepted { didBeginFieldEditing?() }
        return accepted
    }
}

final class FindReplaceFieldCell: NSTextFieldCell {
    private let editorProvider = FindFieldEditorProvider()

    /// 途中に改行を含む文字列がペーストされたときの処理 (`FindFieldEditor` 参照)。
    var multilinePasteHandler: ((String) -> FindFieldEditor.MultilinePaste?)? {
        get { editorProvider.multilinePasteHandler }
        set { editorProvider.multilinePasteHandler = newValue }
    }

    override func fieldEditor(for controlView: NSView) -> NSTextView? {
        editorProvider.fieldEditor()
    }
}
