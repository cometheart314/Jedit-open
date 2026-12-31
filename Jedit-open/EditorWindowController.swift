//
//  EditorWindowController.swift
//  Jedit-open
//
//  Created by 松本慧 on 2025/12/26.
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
import os.log

// MARK: - Display Mode

enum DisplayMode {
    case continuous  // 通常モード（連続スクロール）
    case page        // ページモード（ページネーション）
}

// MARK: - Split Mode

enum SplitMode {
    case none        // スプリットなし
    case horizontal  // 水平スプリット（上下に分割）
    case vertical    // 垂直スプリット（左右に分割）
}

// MARK: - Line Wrap Mode (for Continuous mode)

enum LineWrapMode {
    case paperWidth   // 用紙幅に合わせる
    case windowWidth  // ウィンドウ幅に合わせる（デフォルト）
    case noWrap       // 行を折り返さない
    case fixedWidth   // 固定幅に合わせる
}

class EditorWindowController: NSWindowController, NSLayoutManagerDelegate, NSSplitViewDelegate, NSWindowDelegate, NSMenuItemValidation, NSToolbarDelegate {

    // MARK: - Toolbar Item Identifiers

    static let findToolbarItemIdentifier = NSToolbarItem.Identifier("FindItem")
    static let encodingToolbarItemIdentifier = NSToolbarItem.Identifier("EncodingItem")
    static let lineEndingToolbarItemIdentifier = NSToolbarItem.Identifier("LineEndingItem")
    static let bomToolbarItemIdentifier = NSToolbarItem.Identifier("BomItem")
    static let writingProgressToolbarItemIdentifier = NSToolbarItem.Identifier("WritingProgressItem")
    static let bookmarkToolbarItemIdentifier = NSToolbarItem.Identifier("BookmarkItem")
    static let speakToolbarItemIdentifier = NSToolbarItem.Identifier("SpeakItem")

    // MARK: - IBOutlets

    @IBOutlet weak var splitView: NSSplitView!
    @IBOutlet weak var scrollView2: ScalingScrollView!
    @IBOutlet weak var scrollView1: ScalingScrollView!

    // MARK: - Toolbar

    var encodingToolbarItem: NSToolbarItem?
    var lineEndingToolbarItem: NSToolbarItem?
    var bomToolbarItem: NSToolbarItem?
    var writingProgressToolbarItem: NSToolbarItem?
    lazy var writingGoalPanel = WritingGoalPanel()
    /// ツールバー非表示時にインスタンスを保持する（window.toolbar = nil にしても参照を保持）
    var cachedToolbar: NSToolbar?

    // MARK: - Image Resize

    var imageResizeController: ImageResizeController?

    // MARK: - Find Bar

    var findBarViewController: FindBarViewController?
    var splitViewTopConstraint: NSLayoutConstraint?

    /// 現在の検索結果の範囲配列を返す（ブックマークパネルからの参照用）
    var currentFindResultRanges: [NSRange] {
        return findBarViewController?.currentResult.ranges ?? []
    }

    // MARK: - Sidebar Pane

    /// SidebarPaneProvider が描画する左サイドバーのコンテナ。
    /// 設置済みかは `isSidebarPaneInstalled` で判定する。
    var sidebarPaneContainer: NSView?
    /// 左サイドバーの幅制約。表示時は `sidebarPaneVisibleWidth`、非表示時は 0。
    var sidebarPaneWidthConstraint: NSLayoutConstraint?
    /// プロバイダー識別子 → 各プロバイダーのビュー（サイドバー内に縦積み）。
    var sidebarPaneViews: [String: NSView] = [:]
    /// プロバイダー識別子 → 各プロバイダーが生成した NSViewController（保持用）。
    var sidebarPaneViewControllers: [String: NSViewController] = [:]
    /// プロバイダー識別子の表示順（縦積みの上から下）。
    var sidebarPaneOrder: [String] = []
    /// プロバイダー識別子 → プロバイダー定義。
    var sidebarPaneProviders: [String: SidebarPaneProvider] = [:]
    /// 設置済みフラグ（重複インストール防止）。
    var isSidebarPaneInstalled: Bool = false

    // MARK: - Properties

    var textDocument: Document? {
        return document as? Document
    }

    var splitMode: SplitMode = .none
    var isSettingUpSplit: Bool = false  // setSplitMode リエントランシー防止
    /// 最後にフォーカスを持っていたテキストビュー。
    /// サイドバー等にフォーカスが移った後も「カーソルのあったペイン」を特定するために使う。
    weak var lastFocusedTextView: NSTextView?
    // 直前の分割比率（第1ペインの割合）。解除→再分割で復元する。未分割なら nil
    var lastVerticalSplitRatio: CGFloat?    // 左右分割
    var lastHorizontalSplitRatio: CGFloat?  // 上下分割
    /// 分割・拡大縮小のたびに進める世代番号。表示位置の復元 (applyViewAnchors) が、
    /// あとから行われた操作に追い越されたら打ち切るために使う。
    var viewAnchorGeneration: Int = 0

    // 表示モード
    var displayMode: DisplayMode = .continuous
    var lineNumberMode: LineNumberMode = .none
    var isInspectorBarVisible: Bool = false  // Inspector Barの表示状態
    private var isInspectorBarInitialized: Bool = false  // Inspector Bar初期化済みフラグ
    var isRulerVisible: Bool = false  // ルーラーの表示状態
    var rulerType: NewDocData.ViewData.RulerType = .character  // ルーラーの単位タイプ
    var invisibleCharacterOptions: InvisibleCharacterOptions = .none  // 不可視文字の表示オプション
    var isVerticalLayout: Bool = false {  // 縦書きレイアウト
        didSet { findBarViewController?.isVerticalLayout = isVerticalLayout }
    }
    var lineWrapMode: LineWrapMode = .windowWidth  // 行折り返しモード（Continuousモード用）
    var fixedWrapWidthInChars: Int = 80  // 固定幅（fixedWidthモード用、文字数）

    // 行番号ビュー
    var lineNumberView1: LineNumberView?
    var lineNumberView2: LineNumberView?
    var lineNumberWidthConstraint1: NSLayoutConstraint?
    var lineNumberWidthConstraint2: NSLayoutConstraint?

    // ページネーション関連
    var layoutManager1: NSLayoutManager?
    var layoutManager2: NSLayoutManager?
    var textContainers1: [NSTextContainer] = []
    var textViews1: [NSTextView] = []
    var textContainers2: [NSTextContainer] = []
    var textViews2: [NSTextView] = []
    var pagesView1: MultiplePageView?
    var pagesView2: MultiplePageView?

    // スクロール位置復元用（レイアウト完了待ち）
    private var pendingScrollPosition: NSPoint?

    /// 初期オープン時に縦書きページモードのスクロール位置を復元中かどうか。
    /// 縦書きページモードはレイアウト後に scrollToFirstPageForVerticalLayout() で
    /// 先頭ページ（右端）へ自動スクロールするが、これが復元位置を上書きしてしまう。
    /// 復元中はこの自動スクロールを1回だけスキップさせるためのフラグ。
    private var isRestoringInitialScrollPosition = false

    // ページ設定（document.printInfo から取得）
    // Note: NSPrintInfo.paperSize は orientation に応じて既に調整されている
    // （landscape の場合は width > height となっている）
    private var pageWidth: CGFloat {
        guard let printInfo = textDocument?.printInfo else {
            return 595.0  // デフォルト: A4サイズ相当（ポイント）
        }
        return printInfo.paperSize.width
    }

    private var pageHeight: CGFloat {
        guard let printInfo = textDocument?.printInfo else {
            return 842.0  // デフォルト: A4サイズ相当（ポイント）
        }
        return printInfo.paperSize.height
    }

    private var pageMargin: CGFloat {
        // printInfo のマージンの平均値を使用（簡略化）
        // より正確には、各マージンを個別に使用すべきだが、
        // 現在の MultiplePageView は均一マージンを想定している
        guard let printInfo = textDocument?.printInfo else {
            return 72.0  // デフォルト: 1インチ（72ポイント）
        }
        // 左右マージンの平均を使用（横書きの場合）
        return (printInfo.leftMargin + printInfo.rightMargin) / 2.0
    }

    /// ページ設定の「スケール」(100% = 1.0)。
    /// 用紙サイズ・余白は物理サイズのまま、本文だけをこの倍率で縮小/拡大表示する。
    var pagePrintScale: CGFloat {
        let raw = textDocument?.printInfo.scalingFactor ?? 1.0
        return (raw.isFinite && raw > 0) ? min(max(raw, 0.05), 10.0) : 1.0
    }

    var pageTopMargin: CGFloat {
        textDocument?.printInfo.topMargin ?? 72.0
    }

    private var pageBottomMargin: CGFloat {
        textDocument?.printInfo.bottomMargin ?? 72.0
    }

    var pageLeftMargin: CGFloat {
        textDocument?.printInfo.leftMargin ?? 72.0
    }

    private var pageRightMargin: CGFloat {
        textDocument?.printInfo.rightMargin ?? 72.0
    }

    private let pageSpacing: CGFloat = 20.0 // ページ間のスペース

    // NotificationCenter observers
    private var textViewObservers: [Any] = []
    private var contentViewObservers: [Any] = []

    /// fixTextListRenderingIfNeeded を既に適用した textStorage への弱参照。
    /// 初回ロード時の RTF レンダリング修復は必要だが、display mode 切替 / split view
    /// 切替などで setupTextViews が再呼出されたときの再ラウンドトリップは不要
    /// (textStorage 内容を保ったまま replaceCharacters が走り、保存時のシリアライズ
    /// 結果が変わってしまう = リストマーカー表現の drift などの原因になる)。
    /// 同じ textStorage に対しては 1 度だけ走らせるためのキャッシュ。
    private weak var lastFixedListRenderingStorage: NSTextStorage?

    deinit {
        // 保留中の統計計算をキャンセル
        statisticsWorkItem?.cancel()
        statisticsWorkItem = nil
        selectionSyncWorkItem?.cancel()
        selectionSyncWorkItem = nil
        // KVO observerを解除
        if let contentView = self.window?.contentView {
            contentView.removeObserver(self, forKeyPath: "effectiveAppearance")
        }
        // NotificationCenter observerを解除
        NotificationCenter.default.removeObserver(self)
        // contentViewObservers (selector ベースに移行済み、token は持たない)。
        // self が target なので removeObserver(self) で除去されるが、念のため
        // 配列を空にしておく。
        contentViewObservers.removeAll()
    }

    // MARK: - Window Lifecycle

    override func windowDidLoad() {
        super.windowDidLoad()

        // WindowDelegateを設定
        self.window?.delegate = self

        // SplitViewのデリゲートを設定
        splitView?.delegate = self

        // 初期状態では2つ目のペインを非表示にする
        if let splitView = splitView, splitView.subviews.count > 1 {
            splitView.subviews[1].isHidden = true
            splitMode = .none
        }

        // 行番号ビュー幅変更通知を監視
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(lineNumberSizeDidChange(_:)),
            name: LineNumberView.widthDidChangeNotification,
            object: nil
        )
        // 行番号ビュー高さ変更通知を監視（縦書き時）
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(lineNumberSizeDidChange(_:)),
            name: LineNumberView.heightDidChangeNotification,
            object: nil
        )

        // 行番号モード変更通知を監視（行番号ビューからのクリックメニュー）
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(lineNumberModeDidChange(_:)),
            name: LineNumberView.lineNumberModeDidChangeNotification,
            object: nil
        )

        // ドキュメントタイプ変更通知を監視
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(documentTypeDidChange(_:)),
            name: Document.documentTypeDidChangeNotification,
            object: nil
        )

        // printInfo変更通知を監視（Page Setupダイアログからの変更）
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(printInfoDidChange(_:)),
            name: Document.printInfoDidChangeNotification,
            object: nil
        )

        // ズーム変更通知を監視（ルーラーのキャレット位置更新用）
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(magnificationDidChange(_:)),
            name: ScalingScrollView.magnificationDidChangeNotification,
            object: nil
        )

        // エンコーディングリスト変更通知を監視
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(encodingsListDidChange(_:)),
            name: .encodingsListChanged,
            object: nil
        )

        // アピアランス変更を監視
        if let window = self.window {
            window.contentView?.addObserver(self, forKeyPath: "effectiveAppearance", options: [.new], context: nil)
        }

        // splitView の上端制約を保存（Find Bar 挿入用）
        if let contentView = window?.contentView, let splitView = self.splitView {
            for constraint in contentView.constraints {
                if let firstItem = constraint.firstItem as? NSView,
                   firstItem === splitView,
                   constraint.firstAttribute == .top {
                    splitViewTopConstraint = constraint
                    break
                }
            }
        }

        // ツールバーのセットアップ（コードで作成）
        setupEncodingToolbarItem()

        // TextStorageを設定
        setupTextStorage()

        // プリセットデータがあれば適用
        // Note: windowDidLoadの時点ではdocumentがまだ関連付けられていない場合があるため、
        //       Document.windowControllerDidLoadNibからも呼び出される
        applyPresetData()

        // リッチテキストのLightモード設定を適用
        applyRichTextLightModeAppearance()

        // テキストタイプボタンの初期化
        updateTextTypeButtons()

        // 編集ロックボタンの初期化
        updateEditLockButtons()

        // テキスト編集設定の変更を監視
        observeTextEditingPreferences()

        // リッチテキストLightモード設定の変更を監視
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(richTextLightModeSettingChanged(_:)),
            name: NSNotification.Name("RichTextLightModeSettingChanged"),
            object: nil
        )

        // ファイル読み込み〜applyPresetData() の過程で textStorage が変更され、
        // UndoManager にアクションが記録される。RunLoop 終了時に
        // _endTopLevelGroupings 経由で changeDone が発火して "Edited" マークがつくため、
        // 次のイベントループで UndoManager をクリアし、変更カウントもリセットする。
        (document as? Document)?.scheduleFinishInitialLoading()

        // SidebarPaneProvider があれば左サイドバーを差し込む
        // （windowDidLoad の時点では document が未関連付けの場合があるため、
        //   Document.windowControllerDidLoadNib からも再呼出される）
        installSidebarPaneIfNeeded()
    }

    override func observeValue(forKeyPath keyPath: String?, of object: Any?, change: [NSKeyValueChangeKey : Any]?, context: UnsafeMutableRawPointer?) {
        if keyPath == "effectiveAppearance" {
            // メインスレッドで即座に実行
            if Thread.isMainThread {
                updateTextColorForAppearance()
            } else {
                DispatchQueue.main.async { [weak self] in
                    self?.updateTextColorForAppearance()
                }
            }
        } else {
            super.observeValue(forKeyPath: keyPath, of: object, change: change, context: context)
        }
    }

    private func updateTextColorForAppearance() {
        let isPlainText = textDocument?.documentType == .plain
        let presetColors = textDocument?.presetData?.fontAndColors.colors

        // プレーンテキストの場合のみ文字色を変更。
        // ユーザーがカスタム文字色を指定している場合はそれを尊重し、未指定（システム動的色）
        // の場合のみダーク/ライト切替に追従して .textColor を再適用する。
        if isPlainText, let textStorage = textDocument?.textStorage {
            let fullRange = NSRange(location: 0, length: textStorage.length)
            if fullRange.length > 0 {
                let charColor = presetColors?.character.nsColor ?? .textColor
                textStorage.jeditAddAttributes([.foregroundColor: charColor], range: fullRange)
            }
        }

        // リッチテキストでDynamic Colors（システムカラー）を使用している場合は再適用
        if !isPlainText, let colors = presetColors {
            // 背景色または文字色がDynamicカラーの場合は色を再適用
            if colors.background.isDynamic || colors.character.isDynamic {
                applyColorsToTextViews(colors)
                return
            }
        }

        // 背景色を更新する。
        // presetData にカスタム背景色（例: 空色）がある場合は setupContinuousMode と同じく
        // それを尊重する。無い場合のみシステム色（プレーン）/白（リッチ）にフォールバックする。
        // （以前は presetData を無視してプレーンは .textBackgroundColor、リッチは .white で
        //  上書きしていたため、カスタム背景色が保存やアピアランス変更のたびに失われていた）
        let bgColor = presetColors?.background.nsColor ?? (isPlainText ? NSColor.textBackgroundColor : NSColor.white)
        let fgColor = presetColors?.character.nsColor ?? NSColor.textColor
        switch displayMode {
        case .continuous:
            if let scrollView = scrollView1,
               let textView = scrollView.documentView as? NSTextView {
                textView.backgroundColor = bgColor
                scrollView.backgroundColor = bgColor
                if isPlainText {
                    textView.jeditSetWholeTextAttribute(.foregroundColor, value: fgColor)
                }
            }
            if let scrollView = scrollView2,
               !scrollView.isHidden,
               let textView = scrollView.documentView as? NSTextView {
                textView.backgroundColor = bgColor
                scrollView.backgroundColor = bgColor
                if isPlainText {
                    textView.jeditSetWholeTextAttribute(.foregroundColor, value: fgColor)
                }
            }
        case .page:
            // ページモードではMultiplePageViewが背景を描画するため、
            // TextViewの背景色更新は不要（パフォーマンス最適化）
            // MultiplePageViewは自動的にneedsDisplay=trueになる

            // プレーンテキストの場合のみテキスト色を更新（textStorageで一括更新済み）
            // リッチテキストの場合は何もしない（背景は.clearのまま）
            break
        }
    }

    /// リッチテキストのLightモード設定を適用
    private func applyRichTextLightModeAppearance() {
        let isRichText = textDocument?.documentType != .plain
        let alwaysUseLightMode = UserDefaults.standard.bool(forKey: UserDefaults.Keys.richTextAlwaysUsesLightMode)

        // リッチテキストでLightモード設定がオンの場合、スクロールビューにLightアピアランスを設定
        let appearance: NSAppearance? = (isRichText && alwaysUseLightMode) ? NSAppearance(named: .aqua) : nil

        scrollView1?.appearance = appearance
        scrollView2?.appearance = appearance
        pagesView1?.appearance = appearance
        pagesView2?.appearance = appearance
    }

    @objc private func richTextLightModeSettingChanged(_ notification: Notification) {
        applyRichTextLightModeAppearance()
    }

    /// テキストタイプボタンを更新
    private func updateTextTypeButtons() {
        let typeName = textTypeShortName()
        scrollView1?.updateTextTypeButton(typeName: typeName)
        scrollView2?.updateTextTypeButton(typeName: typeName)
    }

    /// ステータスバー用の書類タイプ略称を返す
    private func textTypeShortName() -> String {
        guard let document = textDocument else { return "Plain" }

        // Markdown
        if document.isMarkdownDocument {
            return "MD"
        }

        // インポートされた Word/ODT ドキュメント
        if document.isImportedDocument, let fileURL = document.fileURL {
            switch fileURL.pathExtension.lowercased() {
            case "doc":
                return "DOC"
            case "docx":
                return "DOCX"
            case "xml":
                return "XML"
            case "odt":
                return "ODT"
            default:
                break
            }
        }

        switch document.documentType {
        case .plain:
            return "Plain"
        case .rtf:
            return "Rich"
        case .rtfd:
            return "RTFD"
        case .docFormat:
            return "DOC"
        case .officeOpenXML:
            return "DOCX"
        case .wordML:
            return "XML"
        default:
            return "Rich"
        }
    }

    /// 編集ロックボタンを更新
    func updateEditLockButtons() {
        let isEditable = currentTextView()?.isEditable ?? true
        scrollView1?.updateEditLockButton(isEditable: isEditable)
        scrollView2?.updateEditLockButton(isEditable: isEditable)
    }

    @objc private func documentTypeDidChange(_ notification: Notification) {
        // 自分のドキュメントからの通知かを確認
        guard let document = notification.object as? Document,
              document === textDocument else { return }

        // 初期化済みでない場合のみ、ドキュメントタイプに基づいて設定
        if !isInspectorBarInitialized {
            isInspectorBarInitialized = true
            isInspectorBarVisible = (document.documentType != .plain)
            updateInspectorBarVisibility()
        }

        // リッチテキストのLightモード設定を適用
        applyRichTextLightModeAppearance()

        // ドキュメント読み込み後にアピアランスに応じた色を適用
        // （プレーンテキストをダークモードで開いた場合に文字色を設定）
        updateTextColorForAppearance()

        // ドキュメントタイプ変更時にテキスト編集設定を再適用
        // （richTextSubstitutionsEnabled の設定に応じて置換オプションを切り替え）
        applyTextEditingPreferences()

        // ツールバーアイテムを更新
        updateEncodingToolbarItem()
        updateLineEndingToolbarItem()
        updateBomToolbarItem()

        // テキストタイプボタンを更新
        updateTextTypeButtons()

        // 編集ロックボタンを更新
        updateEditLockButtons()
    }

    /// AppKit はシートを出している間ツールバーの項目を無効にし、閉じるとシートを出す前の
    /// 状態に戻す。シートの操作で書類の種類が変わると (Markdown の書き込み禁止の解除など)
    /// 前の書類の種類の状態に戻ってしまうので、戻されたあとで更新し直す。
    func windowDidEndSheet(_ notification: Notification) {
        DispatchQueue.main.async { [weak self] in
            guard let self = self, self.window?.attachedSheet == nil else { return }
            self.updateEncodingToolbarItem()
            self.updateLineEndingToolbarItem()
            self.updateBomToolbarItem()
        }
    }

    @objc private func printInfoDidChange(_ notification: Notification) {
        // 自分のドキュメントからの通知かを確認
        guard let document = notification.object as? Document,
              document === textDocument else { return }

        #if DEBUG
        Swift.print("=== printInfoDidChange notification received ===")
        Swift.print("orientation: \(document.printInfo.orientation.rawValue)")
        Swift.print("paperSize: \(document.printInfo.paperSize)")
        #endif

        if displayMode == .page {
            // ページモードを再設定（用紙サイズ、向き、マージンが変更された可能性がある）
            guard let textStorage = textDocument?.textStorage else { return }
            setupPageMode(with: textStorage)
        } else if displayMode == .continuous && lineWrapMode == .paperWidth {
            // 連続モードで「用紙幅に合わせる」の場合、用紙サイズの変更を反映
            applyLineWrapMode(updatePresetData: false)
        }
    }

    /// プリセットデータがあれば適用する（ウィンドウ生成時に一度だけ呼ばれる）
    /// Note: プリセットデータはドキュメント作成時にコピーされ、以降Preferencesの変更とは同期しない
    /// Document.windowControllerDidLoadNibからも呼び出される
    func applyPresetData() {
        guard let presetData = textDocument?.presetData else { return }

        // 表示モードを適用
        let viewData = presetData.view
        displayMode = viewData.pageMode ? .page : .continuous

        // 行番号モードを適用
        switch viewData.lineNumberType {
        case .none:
            lineNumberMode = .none
        case .logical:
            lineNumberMode = .paragraph
        case .physical:
            lineNumberMode = .row
        }

        // ドキュメント幅モードを適用
        switch viewData.docWidthType {
        case .paperWidth:
            lineWrapMode = .paperWidth
        case .windowWidth:
            lineWrapMode = .windowWidth
        case .noWrap:
            lineWrapMode = .noWrap
        case .fixedWidth:
            lineWrapMode = .fixedWidth
            fixedWrapWidthInChars = viewData.fixedDocWidth
        }

        // Inspector Barの表示状態を適用
        isInspectorBarVisible = viewData.showInspectorBar
        isInspectorBarInitialized = true

        // ルーラータイプを適用
        rulerType = viewData.rulerType
        // rulerType.noneでなければルーラーを表示
        isRulerVisible = (viewData.rulerType != .none)

        // 不可視文字の表示設定を適用
        invisibleCharacterOptions = viewData.showInvisibles.toInvisibleCharacterOptions()

        // ツールバーの表示状態を適用
        setToolbarVisible(viewData.showToolBar, updatePreset: false)

        // スケールを適用
        scrollView1?.setZoomLevel(viewData.scale)

        // Editing Direction（縦書き/横書き）を適用
        let formatData = presetData.format
        isVerticalLayout = (formatData.editingDirection == .rightToLeft)

        // TextStorageに行折り返しタイプを設定（setupTextViewsの前に設定する必要がある）
        if let textStorage = textDocument?.textStorage {
            textStorage.setLineBreakingType(presetData.format.wordWrappingType.rawValue)
        }

        // テキストビューを再セットアップ（上記の設定を反映）
        if let textStorage = textDocument?.textStorage {
            setupTextViews(with: textStorage)
        }

        // フォント設定を適用（setupTextViews後に適用、新しいTextViewに反映するため）
        // baseFontName がシステムフォントの内部名（".AppleSystemUIFont" 等）の場合、
        // NSFont(name:) は nil を返す。その場合は systemFont でフォールバックして
        // 必ず typingAttributes にフォントが反映されるようにする。
        let fontData = presetData.fontAndColors
        let baseFont = NSFont(name: fontData.baseFontName, size: fontData.baseFontSize)
            ?? NSFont.systemFont(ofSize: fontData.baseFontSize)

        // フォント・色・段落スタイルはどれも本文全体の属性を変えうる。1 つの編集に
        // まとめ、全文のフォント代替 (fixAttributes) とレイアウト無効化を 1 回で済ませる
        // (7 万行の TSV で 1 回あたり数百ミリ秒かかる)。
        let attributeStorage = textDocument?.textStorage
        attributeStorage?.beginEditing()
        applyFontToTextViews(baseFont)

        // 色設定を適用（setupTextViews後に適用）
        // プレーンテキストでも色設定を適用する
        applyColorsToTextViews(fontData.colors)

        // setupTextViews後にパラグラフスタイル（タブ幅、行間、段落間隔）を適用
        // スペースモードではタブ幅はデフォルト値を使用
        let tabWidthPoints = formatData.effectiveTabWidthPoints
        // 既に本文を持つリッチテキスト書類の場合、RTF に保存されたパラグラフごとの
        // 行間・タブストップ設定を保持する。presetData の値で上書きすると、個別に
        // 設定した行間やルーラーのタブ位置が失われてしまうため。
        // 判定に fileURL を使ってはいけない: テンプレートから作った書類や複製書類は
        // ファイルから読み込んだ本文を持つのに fileURL が nil のため、
        // ルーラーのタブストップが消えてしまう（括弧の位置がずれる）。
        // 新規空書類は本文が空なので、この分岐に入っても影響はない。
        let isExistingRichTextFile = textDocument?.documentType != .plain
            && (textDocument?.textStorage.length ?? 0) > 0
        applyParagraphStyle(
            tabWidthPoints: tabWidthPoints,
            interLineSpacing: formatData.interLineSpacing,
            paragraphSpacingBefore: formatData.paragraphSpacingBefore,
            paragraphSpacingAfter: formatData.paragraphSpacingAfter,
            lineHeightMultiple: formatData.lineHeightMultiple,
            lineHeightMinimum: formatData.lineHeightMinimum,
            lineHeightMaximum: formatData.lineHeightMaximum,
            preserveExistingLineSpacing: isExistingRichTextFile,
            preserveExistingTabStops: isExistingRichTextFile
        )
        attributeStorage?.endEditing()

        // setupTextViews後にルーラー設定を適用（単位設定を含む）
        updateRulerVisibility()

        // setupTextViews後に行番号表示を適用
        updateLineNumberDisplay()

        // setupTextViews後にスケールを再適用（setupTextViewsで上書きされる可能性があるため）
        scrollView1?.setZoomLevel(viewData.scale)

        // ウィンドウサイズと位置を適用
        // プリセットから生成したドキュメントではウィンドウ復元機能を無効にして、
        // プリセットで指定されたフレームを使用する
        if let window = self.window {
            // ウィンドウフレームの自動保存を無効化（プリセットのフレームを優先）
            window.setFrameAutosaveName("")

            // 既存ウィンドウにタブとして合流する場合は保存位置を適用しない
            if !Self.shouldSkipPresetFrameForTabbing(window: window) {
                let newFrame = NSRect(
                    x: viewData.windowX,
                    y: viewData.windowY,
                    width: viewData.windowWidth,
                    height: viewData.windowHeight
                )
                window.setFrame(newFrame, display: true)

                // 次のランループで再適用（システムによる上書き対策）
                DispatchQueue.main.async { [weak self] in
                    guard let window = self?.window else { return }
                    // この時点でタブグループに合流していたら再適用しない
                    // （合流先タブグループのフレームを上書きしないため）
                    if Self.shouldSkipPresetFrameForTabbing(window: window) { return }
                    if window.frame != newFrame {
                        window.setFrame(newFrame, display: true)
                    }
                }
            }
        }

        // スケールと選択範囲の復元（レイアウト完了後に実行）
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            // スケールを再適用（setupTextViewsやウィンドウリサイズでリセットされる場合があるため）
            if viewData.scale != 1.0 {
                self.scrollView1?.setZoomLevel(viewData.scale)
            }
            self.restoreSelectionAndScrollPosition()
        }
    }

    /// 保存された選択範囲とスクロール位置を復元
    private func restoreSelectionAndScrollPosition() {
        guard let presetData = textDocument?.presetData else { return }
        let viewData = presetData.view

        // 診断: 復元しようとしている位置を記録 (「前回と違う位置で開く」問題の調査用。
        // windowWillClose 側の保存ログと突き合わせて、位置がどこで陳腐化するかを特定する)
        Logger(subsystem: "jp.co.artman21.Jedit", category: "position")
            .error("restore doc=\(self.textDocument?.fileURL?.lastPathComponent ?? "?", privacy: .public) selLoc=\(viewData.selectedRangeLocation ?? -1) selLen=\(viewData.selectedRangeLength ?? -1) scrollY=\(viewData.scrollPositionY ?? -1)")

        // 選択範囲を先に復元（スクロール位置より先に行う）
        var restoredSelectedRange: NSRange?
        if let location = viewData.selectedRangeLocation,
           let length = viewData.selectedRangeLength,
           let textStorage = textDocument?.textStorage {
            // テキストの長さを取得
            let textLength = textStorage.length
            // テキストの長さを超えないように調整
            let safeLocation = min(location, textLength)
            let safeLength = min(length, textLength - safeLocation)
            let selectedRange = NSRange(location: safeLocation, length: safeLength)
            restoredSelectedRange = selectedRange

            // Continuousモードの場合
            if displayMode == .continuous,
               let textView = scrollView1?.documentView as? NSTextView {
                textView.setSelectedRange(selectedRange)
            }
            // Pageモードの場合（textViews1配列の最初のテキストビューを使用）
            else if displayMode == .page,
                    let textView = textViews1.first {
                textView.setSelectedRange(selectedRange)
            }
        }

        // 連続モード（全サイズ）: ピクセル位置（scrollPositionY）の復元は使わず、復元した
        // カーソル（選択範囲）位置を scrollRangeToVisible で可視化する。
        //
        // 経緯: 連続モードのピクセル復元は clipView.scroll(to: savedOrigin) で行うが、
        // allowsNonContiguousLayout=true の下では
        //   1) スクロール時点で documentView の高さが未確定（推定値）だと savedOrigin が
        //      クランプされ、中央や文末付近など意図しない位置に着地する
        //   2) スクロール先の可視グリフが生成/保持されておらず NSTextView が真っ白になる
        //      （ウィンドウをリサイズすると再描画が走って直る症状）
        // が起きる。全体レイアウトを強制して高さを確定させても、その後の非同期の隙間で
        // attachment 読み込みや行番号ビューがレイアウトを invalidate すると再発する。
        // 大きなファイルではさらに全体レイアウトがメインスレッドを数秒ブロックする。
        //
        // scrollRangeToVisible（override 済み）は super 内部で対象範囲だけをレイアウトし
        // scrollToVisible を発火するため、可視領域のグリフ生成と再描画を伴い白画面にならず、
        // 全体の高さ確定も不要。着地位置もユーザーが編集していたカーソル位置になり自然。
        // よってサイズに関わらず連続モードはこの方式に統一する。
        //
        // 一方ページモードは独自の動的ページレイアウト経路を持ち、レイアウト完了時に
        // pendingScrollPosition を適用する仕組み（didCompleteLayoutFor）があるため、
        // 従来のピクセル位置復元をそのまま使う（この分岐以降）。
        if displayMode == .continuous {
            let target = restoredSelectedRange ?? NSRange(location: 0, length: 0)
            DispatchQueue.main.async { [weak self] in
                guard let self = self,
                      let scrollView = self.scrollView1,
                      let textView = scrollView.documentView as? NSTextView else { return }

                // 縦書きは保存しておいたスクロール位置をそのまま復元する。
                //
                // カーソル位置基準の scrollRangeToVisible では、キャレットがかろうじて
                // 見える位置にしか寄らないため、文頭を表示して保存しても 1 列目が
                // 16pt ほど欠けた状態で開いていた。また文中まで読み進めていても
                // カーソルが文頭にあれば文頭で開いてしまう。
                // 縦書きは非連続レイアウトを切ってあり (applyNonContiguousLayoutPolicy)、
                // 寸法が推定値から変わることがないので、保存したピクセル位置をそのまま
                // 適用できる。
                //
                // ただし縦書きは本文が frame の右端起点なので、正しい位置に着地させるには
                // 全文のレイアウトが済んでいる必要がある。ここで同期的に ensureLayout すると
                // 大きな書類でビーチボールになるため、AppKit のバックグラウンドレイアウトに
                // 任せ、完了を待ってから適用する (待つ間は暫定位置を出しておく)。
                if self.isVerticalLayout,
                   let scrollX = viewData.scrollPositionX,
                   let scrollY = viewData.scrollPositionY {
                    let saved = NSPoint(x: scrollX, y: scrollY)
                    scrollView.contentView.scroll(to: saved)
                    scrollView.reflectScrolledClipView(scrollView.contentView)
                    self.applyVerticalScrollPositionWhenLayoutCompletes(saved, in: scrollView)
                    return
                }

                self.whenLongLayoutCompletes { [weak textView] in textView?.scrollRangeToVisible(target) }
            }
            return
        }

        // スクロール位置を復元
        // allowsNonContiguousLayout が有効な場合、documentView のサイズは推定値であり、
        // スクロール先のコンテンツがレイアウトされていないと真っ白になる。
        // ensureLayout で全テキストのレイアウトを完了させ、documentView のサイズを
        // 正確に更新してから、次のランループでスクロール位置を適用する。
        if let scrollPositionX = viewData.scrollPositionX,
           let scrollPositionY = viewData.scrollPositionY {
            pendingScrollPosition = NSPoint(x: scrollPositionX, y: scrollPositionY)

            // 縦書きページモードは、レイアウト後に scrollToFirstPageForVerticalLayout() が
            // 先頭ページ（右端）へ自動スクロールして復元位置を上書きしてしまうため、
            // 復元位置がある場合はその自動スクロールを1回スキップさせる。
            if displayMode == .page && isVerticalLayout {
                isRestoringInitialScrollPosition = true
            }

            // Continuousモード: 全テキストのレイアウトを完了させ、
            // documentView (NSTextView) のサイズを正確に更新する。
            // layoutManager1 は Page モード専用なので、
            // NSTextView の layoutManager プロパティを直接使用する。
            if displayMode == .continuous,
               let textView = scrollView1?.documentView as? NSTextView,
               let layoutManager = textView.layoutManager,
               let textContainer = textView.textContainer {
                let textLength = textView.textStorage?.length ?? 0
                if textLength > 0 {
                    // glyphRange(for:) は container 全体のグリフ生成とレイアウトを強制し、
                    // documentView の高さを確定させる。allowsNonContiguousLayout=true では
                    // ensureLayout(forCharacterRange:) だけではレイアウトに「穴」が残り
                    // 高さが確定しないため、行番号ビューが updateSizeAsync で行っているのと
                    // 同じ全体レイアウト強制を行う。これがないと、行番号オフの大きなファイルで
                    // documentView が推定高さのままとなり、scroll(to:) がクランプされて
                    // 前回のスクロール位置が復元されない。
                    _ = layoutManager.glyphRange(for: textContainer)
                    // allowsNonContiguousLayout=true だと 上記後も
                    // NSTextView の frame が自動更新されないため、
                    // usedRect から正確なサイズを取得して手動で更新する
                    let usedRect = layoutManager.usedRect(for: textContainer)
                    let inset = textView.textContainerInset
                    let newHeight = usedRect.height + inset.height * 2
                    if textView.frame.height < newHeight {
                        textView.setFrameSize(NSSize(width: textView.frame.width, height: newHeight))
                    }
                }
            }

            // 連続モードのみ、ここでスクロール位置を適用する（上のプリレイアウト／
            // glyphRange で高さが確定済みなのでクランプされない）。
            // ページモードはここで即時適用してはいけない。この時点ではページ構築が
            // まだ始まっておらず（ページのレイアウトは restore より後の +0.05 で開始）、
            // documentView が本来より短いため末尾位置が中程にクランプされ、さらに
            // applyPendingScrollPosition が pendingScrollPosition を nil にクリアして
            // しまい、全ページ確定後のレイアウトデリゲート側で復元できなくなる。
            // ページモードは pendingScrollPosition を設定するだけにして、全ページ確定時の
            // didCompleteLayoutFor（totalLayoutedChars >= textLength）で適用させる。
            if displayMode == .continuous {
                DispatchQueue.main.async { [weak self] in
                    self?.applyPendingScrollPosition()
                }
            }
        }
    }

    /// 縦書きの復元位置を、レイアウトが全文分そろってから適用する。
    ///
    /// 縦書きは本文が textView の右端を起点に並ぶため、総幅が確定するまで正しい位置に
    /// 着地できない。同期で全文レイアウトを強制するとビーチボールになるので、AppKit の
    /// バックグラウンドレイアウトが進むのを待ち、未レイアウトの文字が無くなった時点で
    /// もう一度適用する。上限を設けて、進まない場合でも打ち切る。
    func applyVerticalScrollPositionWhenLayoutCompletes(_ position: NSPoint,
                                                        in scrollView: NSScrollView,
                                                        attempt: Int = 0) {
        guard let textView = scrollView.documentView as? NSTextView,
              let layoutManager = textView.layoutManager,
              let textStorage = textView.textStorage else { return }

        // 少しずつ組んでいる間は、組み終わってから適用する
        if isLayingOutLongText {
            whenLongLayoutCompletes { [weak self, weak scrollView] in
                guard let self, let scrollView else { return }
                self.applyVerticalScrollPositionWhenLayoutCompletes(position, in: scrollView)
            }
            return
        }

        let laidOut = layoutManager.firstUnlaidCharacterIndex()
        let isComplete = laidOut >= textStorage.length
        // 0.1 秒 × 100 = 10 秒で打ち切る
        guard !isComplete, attempt < 100 else {
            updateTextViewSize(for: scrollView)
            // 保存したあとで本文が短くなったり文字の大きさや行の長さが変わったりしていると、本文の外を
            // 見せて真っ白になるので、本文の範囲に収める。
            let clipView = scrollView.contentView
            let visible = clipView.constrainBoundsRect(NSRect(origin: position, size: clipView.bounds.size))
            clipView.scroll(to: visible.origin)
            scrollView.reflectScrolledClipView(clipView)
            return
        }

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self, weak scrollView] in
            guard let self = self, let scrollView = scrollView else { return }
            self.applyVerticalScrollPositionWhenLayoutCompletes(position,
                                                                in: scrollView,
                                                                attempt: attempt + 1)
        }
    }

    /// ペンディング中のスクロール位置を適用する
    private func applyPendingScrollPosition() {
        guard let scrollPosition = pendingScrollPosition else { return }
        guard let scrollView = self.scrollView1 else { return }
        let clipView = scrollView.contentView

        pendingScrollPosition = nil
        clipView.scroll(to: scrollPosition)
        scrollView.reflectScrolledClipView(clipView)
    }

    /// 現在の選択範囲を取得
    func getCurrentSelectedRange() -> NSRange? {
        if displayMode == .continuous,
           let textView = scrollView1?.documentView as? NSTextView {
            return textView.selectedRange()
        } else if displayMode == .page,
                  let textView = textViews1.first {
            return textView.selectedRange()
        }
        return nil
    }

    /// 選択範囲を設定し、選択範囲の先頭が表示されるようにスクロール
    func restoreSelectionAndScrollToVisible(_ range: NSRange, delay: TimeInterval = 0.1) {
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self = self else { return }
            guard let textStorage = self.textDocument?.textStorage else { return }

            // 長い書類を少しずつ組んでいる間は、行の位置が決まるのを待つ
            if self.isLayingOutLongText {
                self.whenLongLayoutCompletes { [weak self] in self?.restoreSelectionAndScrollToVisible(range, delay: 0) }
                return
            }

            // テキストの長さを超えないように調整
            let textLength = textStorage.length
            let safeLocation = min(range.location, textLength)
            let safeLength = min(range.length, textLength - safeLocation)
            let safeRange = NSRange(location: safeLocation, length: safeLength)

            // Continuousモードの場合
            if self.displayMode == .continuous,
               let textView = self.scrollView1?.documentView as? NSTextView {
                textView.setSelectedRange(safeRange)
                textView.scrollRangeToVisible(safeRange)
            }
            // Pageモードの場合
            else if self.displayMode == .page,
                    let textView = self.textViews1.first {
                textView.setSelectedRange(safeRange)
                textView.scrollRangeToVisible(safeRange)
            }
        }
    }

    /// プリセットのウィンドウフレームのみを適用（showWindows後に呼び出される）
    func applyWindowFrameFromPreset() {
        guard let presetData = textDocument?.presetData else { return }
        guard let window = self.window else { return }

        let viewData = presetData.view
        window.setFrameAutosaveName("")

        // 既存ウィンドウにタブとして合流する場合は、保存位置を適用せず
        // タブグループ側のフレームを尊重する
        if Self.shouldSkipPresetFrameForTabbing(window: window) {
            return
        }

        let newFrame = NSRect(
            x: viewData.windowX,
            y: viewData.windowY,
            width: viewData.windowWidth,
            height: viewData.windowHeight
        )

        // ランループの次のサイクルで実行して、システムのウィンドウ配置処理の後に適用
        DispatchQueue.main.async { [weak self] in
            guard let window = self?.window else { return }
            window.setFrame(newFrame, display: true, animate: false)
        }
    }

    /// システム設定「書類をタブで開く」が有効で、かつ既に他の Jedit ドキュメント
    /// ウィンドウが表示中の場合、新規ウィンドウは既存タブグループに合流する。
    /// その場合は保存されたフレームを適用すると合流先のウィンドウ位置を上書きしてしまうため、
    /// 保存位置の適用をスキップして macOS のタブ合流に任せる。
    static func shouldSkipPresetFrameForTabbing(window: NSWindow) -> Bool {
        // タブ化が明示的に禁止されているウィンドウ（例: ヘルプ）はタブ合流しないので保存位置を尊重する
        if window.tabbingMode == .disallowed { return false }

        // 既に複数ウィンドウのタブグループに属している場合は、システムの「タブで開く」設定に
        // 関わらず保存フレームを適用しない。ユーザが手動でタブバーを表示し「+」ボタンで
        // 新規書類を作成したケースでは、新規ウィンドウが既存タブグループに合流するため、
        // プリセットのフレームを適用するとタブグループ全体の位置・サイズを上書きしてしまう。
        //
        // 注意: ここで window.tabGroup へアクセスしてはいけない。本メソッドは showWindows()
        // 内でウィンドウを前面に出す（orderFront）前にも呼ばれるが、表示前のウィンドウに対して
        // tabGroup を参照すると単独タブグループが確定してしまい、システムの「常にタブで開く」に
        // よる既存ウィンドウへの自動タブ合流が阻害される（別ウィンドウで開いてしまう）。
        // 未タブ化なら nil を返す tabbedWindows で判定し、tabGroup には触れない。
        if let tabbed = window.tabbedWindows, tabbed.count > 1 {
            return true
        }

        let prefersTabs: Bool
        switch NSWindow.userTabbingPreference {
        case .always:
            prefersTabs = true
        case .inFullScreen:
            // フルスクリーン時のみタブ化される設定
            prefersTabs = window.styleMask.contains(.fullScreen)
        case .manual:
            prefersTabs = false
        @unknown default:
            prefersTabs = false
        }
        guard prefersTabs else { return false }

        // 自分以外に表示中の Jedit ドキュメントウィンドウがあるか
        // タブ化が禁止されている他ウィンドウ（ヘルプ等）はタブ先になり得ないので除外する
        return NSApplication.shared.windows.contains { other in
            other !== window
                && other.isVisible
                && other.tabbingMode != .disallowed
                && other.windowController is EditorWindowController
        }
    }

    /// タブバーの「+」ボタンが押されたときに呼ばれるアクション。
    /// AppKit の既定実装ではシステムの「書類をタブで開く」設定に依存して
    /// 別ウィンドウとして開かれてしまうことがあるため、明示的に実装して
    /// 必ず現在のウィンドウのタブグループに新規書類を追加する。
    @objc override func newWindowForTab(_ sender: Any?) {
        guard let currentWindow = self.window else { return }

        // 「新規書類のデフォルト」プリセットで作成する。
        // 選択中プリセット（リッチテキスト等）ではなく Default を使うため、
        // makeUntitledDocument(=init で選択中プリセット適用) の後に明示的に上書きする。
        guard let document = try? NSDocumentController.shared.makeUntitledDocument(
            ofType: "public.plain-text") as? Document else {
            return
        }
        let defaultPreset = DocumentPresetManager.shared.presets.first {
            $0.id == DocumentPreset.builtInDefault.id
        } ?? DocumentPreset.builtInDefault
        document.applyPresetData(defaultPreset.data)
        NSDocumentController.shared.addDocument(document)

        // ウィンドウコントローラを生成（showWindows は呼ばず、タブとして合流させる）。
        // makeWindowControllers 後に window へアクセスすると nib がロードされ
        // windowDidLoad → applyPresetData が走るが、フレームの再適用は
        // addTabbedWindow 後に tabGroup へ合流済みのためスキップされる。
        document.makeWindowControllers()
        guard let newWindow = document.windowControllers.first?.window else { return }

        // 現在のウィンドウのタブグループに追加（フレームはタブグループ側に従う）
        currentWindow.addTabbedWindow(newWindow, ordered: .above)
        newWindow.makeKeyAndOrderFront(sender)
    }

    /// フォントをテキストビューに適用
    func applyFontToTextViews(_ font: NSFont) {
        let isPlainText = textDocument?.documentType == .plain

        // テキストビューは本文 (textStorage) を共有している。編集をまとめておけば
        // 2 つ目以降のビューは本文がすでに基本フォントで一様なので触らずに済む
        // (endEditing の前はフォント代替がまだ走らず、ランが分かれていない)。
        let storage = textDocument?.textStorage
        if isPlainText { storage?.beginEditing() }
        defer { if isPlainText { storage?.endEditing() } }

        // 開いた直後で、読み込み時に同じ基本フォントを当て済みなら本文には触らない
        // (当て直すとフォント代替が全文に走り直す)。使えるのは最初の 1 回だけ。
        let fontAlreadyApplied = isPlainText && textDocument?.loadedBasicFont == font
        textDocument?.loadedBasicFont = nil
        func applyPlainTextFont(_ textView: NSTextView) {
            if fontAlreadyApplied {
                var attrs = textView.typingAttributes
                attrs[.font] = font
                textView.typingAttributes = attrs
            } else {
                textView.jeditSetWholeTextAttribute(.font, value: font)
            }
        }

        // Continuous モードの場合
        if let scrollView = scrollView1,
           let textView = scrollView.documentView as? NSTextView {
            if isPlainText {
                // プレーンテキスト: textStorage全体のフォントを設定
                applyPlainTextFont(textView)
            } else {
                // リッチテキスト: typingAttributesのみ更新（既存の属性を保持）
                var attrs = textView.typingAttributes
                attrs[.font] = font
                textView.typingAttributes = attrs
            }
        }
        if let scrollView = scrollView2,
           !scrollView.isHidden,
           let textView = scrollView.documentView as? NSTextView {
            if isPlainText {
                applyPlainTextFont(textView)
            } else {
                var attrs = textView.typingAttributes
                attrs[.font] = font
                textView.typingAttributes = attrs
            }
        }

        // Page モードの場合
        for textView in textViews1 {
            if isPlainText {
                applyPlainTextFont(textView)
            } else {
                var attrs = textView.typingAttributes
                attrs[.font] = font
                textView.typingAttributes = attrs
            }
        }
        for textView in textViews2 {
            if isPlainText {
                applyPlainTextFont(textView)
            } else {
                var attrs = textView.typingAttributes
                attrs[.font] = font
                textView.typingAttributes = attrs
            }
        }

        // 空白の幅が変わるので、折り返し行のインデントを付け直す
        if isPlainText && !fontAlreadyApplied {
            reapplyWrappedLineIndentIfNeeded()
        }
    }

    /// タブ幅をテキストビューに適用
    func applyTabWidth(_ tabWidthPoints: CGFloat) {
        // presetDataから行間・段落間隔を取得してapplyParagraphStyleを呼び出す
        let format = textDocument?.presetData?.format
        let interLineSpacing = format?.interLineSpacing ?? 0
        let paragraphSpacingBefore = format?.paragraphSpacingBefore ?? 0
        let paragraphSpacingAfter = format?.paragraphSpacingAfter ?? 0
        let lineHeightMultiple = format?.lineHeightMultiple ?? 1.0
        let lineHeightMinimum = format?.lineHeightMinimum ?? 0
        let lineHeightMaximum = format?.lineHeightMaximum ?? 0
        applyParagraphStyle(
            tabWidthPoints: tabWidthPoints,
            interLineSpacing: interLineSpacing,
            paragraphSpacingBefore: paragraphSpacingBefore,
            paragraphSpacingAfter: paragraphSpacingAfter,
            lineHeightMultiple: lineHeightMultiple,
            lineHeightMinimum: lineHeightMinimum,
            lineHeightMaximum: lineHeightMaximum
        )
    }

    /// パラグラフスタイル（タブ幅、行間、段落間隔）をテキストビューに適用
    /// applyToExistingText: 既存テキストにも適用するかどうか（Line Spacingパネルからの変更時はfalse）
    func applyParagraphStyle(
        tabWidthPoints: CGFloat,
        interLineSpacing: CGFloat,
        paragraphSpacingBefore: CGFloat,
        paragraphSpacingAfter: CGFloat,
        lineHeightMultiple: CGFloat = 1.0,
        lineHeightMinimum: CGFloat = 0,
        lineHeightMaximum: CGFloat = 0,
        applyToExistingText: Bool = true,
        preserveExistingLineSpacing: Bool = false,
        preserveExistingTabStops: Bool = false
    ) {
        // デフォルトのパラグラフスタイルを作成
        // (プレーンテキストの読み込み時 (Document.applyBasicFontIfPlainText) と同じ作り方)
        let defaultParagraphStyle = NSMutableParagraphStyle.jeditDefault(
            tabWidthPoints: tabWidthPoints,
            interLineSpacing: interLineSpacing,
            paragraphSpacingBefore: paragraphSpacingBefore,
            paragraphSpacingAfter: paragraphSpacingAfter,
            lineHeightMultiple: lineHeightMultiple,
            lineHeightMinimum: lineHeightMinimum,
            lineHeightMaximum: lineHeightMaximum)

        // Continuous モードの場合
        if let scrollView = scrollView1,
           let textView = scrollView.documentView as? NSTextView {
            textView.defaultParagraphStyle = defaultParagraphStyle
            // typingAttributesにもパラグラフスタイルを設定
            var typingAttrs = textView.typingAttributes
            typingAttrs[.paragraphStyle] = defaultParagraphStyle
            textView.typingAttributes = typingAttrs
        }
        if let scrollView = scrollView2,
           !scrollView.isHidden,
           let textView = scrollView.documentView as? NSTextView {
            textView.defaultParagraphStyle = defaultParagraphStyle
            var typingAttrs = textView.typingAttributes
            typingAttrs[.paragraphStyle] = defaultParagraphStyle
            textView.typingAttributes = typingAttrs
        }

        // Page モードの場合
        for textView in textViews1 {
            textView.defaultParagraphStyle = defaultParagraphStyle
            var typingAttrs = textView.typingAttributes
            typingAttrs[.paragraphStyle] = defaultParagraphStyle
            textView.typingAttributes = typingAttrs
        }
        for textView in textViews2 {
            textView.defaultParagraphStyle = defaultParagraphStyle
            var typingAttrs = textView.typingAttributes
            typingAttrs[.paragraphStyle] = defaultParagraphStyle
            textView.typingAttributes = typingAttrs
        }

        // 既存のテキストにもパラグラフスタイルを適用（既存のスタイルを保持しつつ設定を更新）
        // applyToExistingTextがfalseの場合はスキップ（Undo対応の別メソッドで適用する）
        if applyToExistingText, let textStorage = textDocument?.textStorage, textStorage.length > 0 {
            let fullRange = NSRange(location: 0, length: textStorage.length)
            let isPlainText = textDocument?.documentType == .plain

            textStorage.beginEditing()
            if isPlainText {
                // プレーンテキストの場合は全範囲に一括で設定（enumerateAttribute不要）
                // 同じスタイルがすでに当たっていれば触らない（全文の fixAttributes を避ける）
                textStorage.jeditSetAttributeIfNeeded(.paragraphStyle, value: defaultParagraphStyle, range: fullRange)
                // 段落ごとの折り返し行のインデントを付け直す (全文を同じ段落スタイルにしたため)
                reapplyWrappedLineIndentIfNeeded()
            } else {
                // リッチテキストの場合は既存のスタイルを保持しつつ設定を更新
                textStorage.enumerateAttribute(.paragraphStyle, in: fullRange, options: []) { value, range, _ in
                    let newStyle: NSMutableParagraphStyle
                    if let existingStyle = value as? NSParagraphStyle {
                        newStyle = existingStyle.mutableCopy() as! NSMutableParagraphStyle
                    } else {
                        newStyle = NSMutableParagraphStyle()
                    }
                    // タブ幅を適用
                    newStyle.defaultTabInterval = tabWidthPoints
                    // preserveExistingTabStops が true の場合、
                    // RTFから読み込んだパラグラフごとのタブストップ設定を保持する。
                    if !preserveExistingTabStops || value == nil {
                        newStyle.tabStops = []
                    }
                    // preserveExistingLineSpacing が true の場合、
                    // RTFから読み込んだパラグラフごとの行間設定を保持する。
                    // 既存のスタイルがない場合のみ presetData の値を適用する。
                    if !preserveExistingLineSpacing || value == nil {
                        newStyle.lineHeightMultiple = lineHeightMultiple
                        newStyle.minimumLineHeight = lineHeightMinimum
                        newStyle.maximumLineHeight = lineHeightMaximum
                        newStyle.lineSpacing = interLineSpacing
                        newStyle.paragraphSpacingBefore = paragraphSpacingBefore
                        newStyle.paragraphSpacing = paragraphSpacingAfter
                    }
                    textStorage.addAttribute(.paragraphStyle, value: newStyle, range: range)
                }
            }
            textStorage.endEditing()
        }
    }

    /// ページモードで新しく作るテキストビューに書類の色設定を反映する
    ///
    /// ページはレイアウトの進行に応じてあとから追加されるため (addPage)、
    /// applyColorsToTextViews を呼んだ時点で存在しないページには色が効かない。
    /// 作成時に白で固定すると、カスタム背景色の書類を開いたときにマージン
    /// (MultiplePageView は presetData から描画) だけ色が付き、本文が白になる。
    func applyDocumentColors(toNewPageTextView textView: NSTextView) {
        let isPlainText = textDocument?.documentType == .plain
        guard let colors = textDocument?.presetData?.fontAndColors.colors else {
            // ダークモード対応（プレーンテキストのみ）
            // リッチテキストは白背景固定（文字色はユーザー設定を保持）
            if isPlainText {
                textView.backgroundColor = .textBackgroundColor
                textView.jeditSetWholeTextAttribute(.foregroundColor, value: NSColor.textColor)
            } else {
                textView.backgroundColor = .white
            }
            return
        }
        textView.backgroundColor = colors.background.nsColor
        textView.insertionPointColor = colors.caret.nsColor
        var selectedAttributes = textView.selectedTextAttributes
        selectedAttributes[.backgroundColor] = colors.highlight.nsColor
        textView.selectedTextAttributes = selectedAttributes
        // リッチテキストでは既存の色属性を保持するため、textColorは設定しない
        if isPlainText {
            textView.jeditSetWholeTextAttribute(.foregroundColor, value: colors.character.nsColor)
        }
    }

    /// 色設定をテキストビューに適用
    func applyColorsToTextViews(_ colors: NewDocData.FontAndColorsData.Colors) {
        let isPlainText = textDocument?.documentType == .plain

        // テキストビューの色を適用するヘルパー
        func applyTextViewColors(_ textView: NSTextView, scrollView: NSScrollView? = nil) {
            textView.backgroundColor = colors.background.nsColor
            textView.insertionPointColor = colors.caret.nsColor
            var newAttributes = textView.selectedTextAttributes
            newAttributes[.backgroundColor] = colors.highlight.nsColor
            textView.selectedTextAttributes = newAttributes

            // プレーンテキストの場合は全文に適用するtextColorを設定
            // リッチテキストでは既存テキストの色属性は保持しつつ、以降の入力に
            // 反映させるため typingAttributes に文字色を設定する（フォントと同様）。
            // テキストがある場合はカーソル移動時に setSelectedRanges で上書きされるため、
            // 実質的に空の新規書類で初期文字色を効かせる役割となる。
            if isPlainText {
                textView.jeditSetWholeTextAttribute(.foregroundColor, value: colors.character.nsColor)
            } else {
                var attrs = textView.typingAttributes
                attrs[.foregroundColor] = colors.character.nsColor
                textView.typingAttributes = attrs
            }

            // 不可視文字の色を適用
            if let layoutManager = textView.layoutManager as? InvisibleCharacterLayoutManager {
                layoutManager.invisibleCharacterColor = colors.invisible.nsColor
            }

            // ScrollViewの背景色も設定（Continuousモード用）
            scrollView?.backgroundColor = colors.background.nsColor
        }

        // Continuous モードの場合
        if let scrollView = scrollView1,
           let textView = scrollView.documentView as? NSTextView {
            applyTextViewColors(textView, scrollView: scrollView)
        }
        if let scrollView = scrollView2,
           !scrollView.isHidden,
           let textView = scrollView.documentView as? NSTextView {
            applyTextViewColors(textView, scrollView: scrollView)
        }

        // Page モードの場合
        for textView in textViews1 {
            applyTextViewColors(textView)
        }
        for textView in textViews2 {
            applyTextViewColors(textView)
        }

        // 行番号ビューの色を適用（Continuousモード）
        lineNumberView1?.lineNumberColor = colors.lineNumber.nsColor
        lineNumberView1?.lineNumberBackgroundColor = colors.lineNumberBackground.nsColor
        lineNumberView2?.lineNumberColor = colors.lineNumber.nsColor
        lineNumberView2?.lineNumberBackgroundColor = colors.lineNumberBackground.nsColor

        // ページモードのヘッダー・フッター・行番号色・背景色を適用
        pagesView1?.headerColor = colors.header.nsColor
        pagesView1?.footerColor = colors.footer.nsColor
        pagesView1?.lineNumberTextColor = colors.lineNumber.nsColor
        pagesView1?.documentBackgroundColor = colors.background.nsColor
        pagesView2?.headerColor = colors.header.nsColor
        pagesView2?.footerColor = colors.footer.nsColor
        pagesView2?.lineNumberTextColor = colors.lineNumber.nsColor
        pagesView2?.documentBackgroundColor = colors.background.nsColor
    }

    @objc private func lineNumberSizeDidChange(_ notification: Notification) {
        // 行番号ビューのサイズが変更されたら制約を更新
        guard displayMode == .continuous else { return }

        guard let lineNumberView = notification.object as? LineNumberView else { return }

        // 制約更新前にスクロール位置を保存
        // Auto Layout による scroll view リサイズが NSTextView の内部的な
        // scrollRangeToVisible を誘発し、カーソルがセンターにスクロールされる問題を防止
        let savedScrollPosition1 = scrollView1?.contentView.bounds.origin
        let savedScrollPosition2 = scrollView2?.contentView.bounds.origin

        if lineNumberView === lineNumberView1 {
            if isVerticalLayout {
                lineNumberWidthConstraint1?.constant = lineNumberView.currentHeight
            } else {
                lineNumberWidthConstraint1?.constant = lineNumberView.currentWidth
            }
        } else if lineNumberView === lineNumberView2 {
            if isVerticalLayout {
                lineNumberWidthConstraint2?.constant = lineNumberView.currentHeight
            } else {
                lineNumberWidthConstraint2?.constant = lineNumberView.currentWidth
            }
        }

        // レイアウト後にスクロール位置を復元
        // constraint 変更は次のレイアウトパスで反映されるため、
        // layoutSubtreeIfNeeded で即座にレイアウトを確定させてからスクロール位置を戻す
        window?.contentView?.layoutSubtreeIfNeeded()

        if let savedOrigin = savedScrollPosition1, let clipView = scrollView1?.contentView {
            clipView.setBoundsOrigin(savedOrigin)
        }
        if let savedOrigin = savedScrollPosition2, let clipView = scrollView2?.contentView {
            clipView.setBoundsOrigin(savedOrigin)
        }
    }

    @objc private func lineNumberModeDidChange(_ notification: Notification) {
        // 自分のドキュメントの行番号ビューからの通知かを確認
        guard let lineNumberView = notification.object as? LineNumberView,
              (lineNumberView === lineNumberView1 || lineNumberView === lineNumberView2) else {
            return
        }

        guard let modeValue = notification.userInfo?["mode"] as? LineNumberMode else {
            return
        }

        // lineNumberModeを更新して表示を更新
        lineNumberMode = modeValue
        updateLineNumberDisplay()
    }

    // MARK: - Setup Methods

    func setupTextStorage() {
        guard let textDocument = self.textDocument else {
            return
        }

        setupTextViews(with: textDocument.textStorage)
    }

    func setupTextViews(with textStorage: NSTextStorage) {
        // プレーンテキストの入力属性 (フォント・文字色・段落スタイル) を、作り直す前の
        // テキストビューから控えておく。作りたてのテキストビューの typingAttributes は
        // Helvetica 12 で、プレーンテキスト (isRichText = false) ではカーソルを動かしても
        // 本文の属性に更新されない。引き継がないと、スプリットや表示モードの切り替えの
        // あとに入力した文字が Helvetica になる。
        let inheritedTypingAttributes: [NSAttributedString.Key: Any]? = {
            guard textDocument?.documentType == .plain else { return nil }
            let oldTextView = (scrollView1?.documentView as? JeditTextView) ?? textViews1.first
            return oldTextView?.typingAttributes
        }()

        // 既存のtextViewのインスペクターバーを閉じる
        if let scrollView = scrollView1,
           let textView = scrollView.documentView as? NSTextView {
            textView.usesInspectorBar = false
        }
        if let scrollView = scrollView2,
           let textView = scrollView.documentView as? NSTextView {
            textView.usesInspectorBar = false
        }
        for textView in textViews1 {
            textView.usesInspectorBar = false
        }
        for textView in textViews2 {
            textView.usesInspectorBar = false
        }

        // 既存の選択範囲変更 observer (selector ベース、self が target) を削除。
        // textViewObservers 配列は旧 block ベース時代の残骸。selector ベースに
        // 切り替え後は token を持たないので self+name で removeObserver する。
        NotificationCenter.default.removeObserver(
            self,
            name: NSTextView.didChangeSelectionNotification,
            object: nil
        )
        textViewObservers.removeAll()

        // contentViewObservers (selector ベース) を name+self で除去。
        // setupTextViews 再呼出時に古い clipView 向けの登録を一括クリアする。
        NotificationCenter.default.removeObserver(
            self,
            name: NSView.frameDidChangeNotification,
            object: nil
        )
        contentViewObservers.removeAll()

        // 長い書類は少しずつ組む (EditorWindowController+LongLayout.swift)。横書きの連続表示は見えるところだけを組むので要らない
        let laysOutGradually = isLongText && (displayMode == .page || isVerticalLayout)
        if laysOutGradually || isLayingOutLongText {
            prepareLongLayout(changingOrientation: isRebuildingForOrientation)
        }

        // 既存のLayoutManagerを削除
        if textStorage.layoutManagers.count > 0 {
            for lm in textStorage.layoutManagers {
                textStorage.removeLayoutManager(lm)
            }
        }

        // レイアウト関連の状態をリセット（ページ追加クールダウン等）
        layoutCooldownUntil.removeAll()
        layoutCheckWorkItem.values.forEach { $0.cancel() }
        layoutCheckWorkItem.removeAll()
        isUpdatingPages = false
        isAddingPage = false
        // 予約済み addPage の解除。ブロック自体はキャンセルできないが、
        // addPage 側の isCurrentLayoutManager ガードで空振りになる。
        // フラグを残すと以降のページ追加が永久に抑止されるためここでリセットする。
        isAddPageScheduled.removeAll()
        lastAddPageLayoutedChar.removeAll()
        // container の charRange キャッシュも古い layoutManager のものは無効
        lastContainerCharRanges.removeAll()

        // 既存のページとlayoutManagerをクリア
        layoutManager1 = nil
        layoutManager2 = nil
        textContainers1.removeAll()
        textViews1.removeAll()
        textContainers2.removeAll()
        textViews2.removeAll()
        pagesView1 = nil
        pagesView2 = nil

        // 既存の行番号ビューをクリアし、ScrollViewの制約を復元
        if lineNumberView1 != nil, let scrollView = scrollView1, let parentView = scrollView.superview {
            lineNumberView1?.removeFromSuperview()
            lineNumberView1 = nil
            lineNumberWidthConstraint1 = nil
            // ScrollViewの制約を復元
            let scrollViewConstraints = parentView.constraints.filter { constraint in
                (constraint.firstItem as? NSView) === scrollView || (constraint.secondItem as? NSView) === scrollView
            }
            NSLayoutConstraint.deactivate(scrollViewConstraints)
            scrollView.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([
                scrollView.leadingAnchor.constraint(equalTo: parentView.leadingAnchor),
                scrollView.trailingAnchor.constraint(equalTo: parentView.trailingAnchor),
                scrollView.topAnchor.constraint(equalTo: parentView.topAnchor),
                scrollView.bottomAnchor.constraint(equalTo: parentView.bottomAnchor)
            ])
        }
        if lineNumberView2 != nil, let scrollView = scrollView2, let parentView = scrollView.superview {
            lineNumberView2?.removeFromSuperview()
            lineNumberView2 = nil
            lineNumberWidthConstraint2 = nil
            // ScrollViewの制約を復元
            let scrollViewConstraints = parentView.constraints.filter { constraint in
                (constraint.firstItem as? NSView) === scrollView || (constraint.secondItem as? NSView) === scrollView
            }
            NSLayoutConstraint.deactivate(scrollViewConstraints)
            scrollView.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([
                scrollView.leadingAnchor.constraint(equalTo: parentView.leadingAnchor),
                scrollView.trailingAnchor.constraint(equalTo: parentView.trailingAnchor),
                scrollView.topAnchor.constraint(equalTo: parentView.topAnchor),
                scrollView.bottomAnchor.constraint(equalTo: parentView.bottomAnchor)
            ])
        }

        // 表示モードに応じてセットアップ
        switch displayMode {
        case .continuous:
            setupContinuousMode(with: textStorage)
            // lineWrapModeに応じたサイズ設定を適用（setupContinuousModeは常にウィンドウ幅で初期化するため）
            // 初期化時はpresetDataを更新しない（読み込んだ設定を保持するため）
            applyLineWrapMode(updatePresetData: false)
        case .page:
            setupPageMode(with: textStorage)
        }

        // 控えておいた入力属性を新しいテキストビューへ引き継ぐ
        if let inheritedTypingAttributes {
            let newTextViews: [NSTextView?] = [
                scrollView1?.documentView as? NSTextView,
                scrollView2?.documentView as? NSTextView
            ] + textViews1 + textViews2
            for case let textView? in newTextViews {
                textView.typingAttributes = inheritedTypingAttributes
            }
        }

        // モード切り替え後にInspector barとルーラーの状態を確実に反映
        updateInspectorBarVisibility()
        updateRulerVisibility()

        // テキスト編集設定を適用
        applyTextEditingPreferences()

        // 設定が済んだので組み始める (ページ表示は setupPageMode で始める)
        if displayMode == .continuous { startLongLayout() }
    }

    private func setupContinuousMode(with textStorage: NSTextStorage) {
        // splitViewの表示されているサブビューの数を取得
        guard let splitView = splitView else { return }
        let visibleSubviews = splitView.subviews.filter { !$0.isHidden }
        let numberOfViews = visibleSubviews.count

        // 必要な数のLayoutManagerを作成（不可視文字表示対応）
        // editorFactory 経由で Pro ビルドでは RubyLayoutManager を返す。
        var layoutManagers: [InvisibleCharacterLayoutManager] = []
        for _ in 0..<numberOfViews {
            let layoutManager = InvisibleCharacterLayoutManager.editorFactory()
            layoutManager.invisibleCharacterOptions = invisibleCharacterOptions
            // 横書きは非連続レイアウトでパフォーマンスを稼ぐ。縦書きでは使わない
            // (理由は applyNonContiguousLayoutPolicy() 参照)。
            layoutManager.allowsNonContiguousLayout = !isVerticalLayout
            textStorage.addLayoutManager(layoutManager)
            layoutManagers.append(layoutManager)
        }

        // TextView1の設定（常に設定）
        if numberOfViews >= 1, let scrollView = scrollView1 {
            let containerInset = textDocument!.containerInset

            // 行番号ビューを設定
            setupLineNumberView(for: scrollView, lineNumberViewRef: &lineNumberView1, constraintRef: &lineNumberWidthConstraint1)

            // TextContainerを作成
            // widthTracksTextView = false で手動でサイズ管理
            let textContainerSize: NSSize
            if isVerticalLayout {
                // 縦書き: 高さ（行の長さ）をウィンドウ高さに合わせる
                let availableHeight = scrollView.contentView.frame.height
                let containerHeight = availableHeight - (containerInset.height * 2)
                textContainerSize = NSSize(width: containerHeight > 0 ? containerHeight : availableHeight, height: CGFloat.greatestFiniteMagnitude)
            } else {
                // 横書き: 幅（行の長さ）をウィンドウ幅に合わせる
                let availableWidth = scrollView.contentView.frame.width
                let containerWidth = availableWidth - (containerInset.width * 2)
                textContainerSize = NSSize(width: containerWidth > 0 ? containerWidth : availableWidth, height: CGFloat.greatestFiniteMagnitude)
            }
            let textContainer = EditorTextContainer(containerSize: textContainerSize)
            // 長い書類では、設定が済むまで組ませない (setupTextViews の最後で始める)
            if laysOutLongVerticalText { textContainer.pause = LayoutPause() }
            textContainer.widthTracksTextView = false
            textContainer.heightTracksTextView = false
            textContainer.lineFragmentPadding = 5.0

            // LayoutManagerにTextContainerを追加
            let layoutManager = layoutManagers[0]
            layoutManager.addTextContainer(textContainer)

            // TextViewを作成（画像クリック対応）
            let availableWidth = scrollView.contentView.frame.width
            let availableHeight = scrollView.contentView.frame.height
            let textViewFrame = NSRect(x: 0, y: 0, width: availableWidth, height: availableHeight)
            let textView = JeditTextView(frame: textViewFrame, textContainer: textContainer)
            textView.isEditable = !(textDocument?.presetData?.view.preventEditing ?? false)
            textView.isSelectable = true
            textView.allowsUndo = true
            // 縦書き/横書きに応じてリサイズ方向を設定
            textView.isHorizontallyResizable = isVerticalLayout
            textView.isVerticallyResizable = !isVerticalLayout
            textView.autoresizingMask = []
            // setLayoutOrientation 前に true にすると、AppKit が横書きコンテキストで
            // インスペクターバーをインストールしてしまい、後で usesInspectorBar = false
            // にしても外せなくなる (縦書き書類を開いた時にバーをオフにできない現象の原因)。
            // ここでは false に保ち、setup 完了後の updateInspectorBarVisibility() で
            // isInspectorBarVisible を反映する。
            textView.usesInspectorBar = false
            textView.usesRuler = true
            textView.usesFindBar = false
            textView.isIncrementalSearchingEnabled = true
            // textContainerInsetで左右と上下のインセットを設定
            textView.textContainerInset = containerInset
            textView.minSize = NSSize(width: 0, height: 0)
            textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
            // Document Colorsが設定されている場合はそれを使用、なければデフォルト
            let isPlainTextDoc = textDocument?.documentType == .plain
            // リッチテキスト書類の場合はisRichTextとimportsGraphicsを設定
            textView.isRichText = !isPlainTextDoc
            textView.importsGraphics = !isPlainTextDoc
            if let colors = textDocument?.presetData?.fontAndColors.colors {
                textView.backgroundColor = colors.background.nsColor
                // リッチテキストでは既存の色属性を保持するため、textColorは設定しない
                if isPlainTextDoc {
                    textView.jeditSetWholeTextAttribute(.foregroundColor, value: colors.character.nsColor)
                }
                scrollView.backgroundColor = colors.background.nsColor
            } else if isPlainTextDoc {
                // ダークモード対応（プレーンテキストのみ）
                textView.backgroundColor = .textBackgroundColor
                textView.jeditSetWholeTextAttribute(.foregroundColor, value: NSColor.textColor)
                scrollView.backgroundColor = .textBackgroundColor
            } else {
                // リッチテキストは白背景固定（文字色はユーザー設定を保持）
                textView.backgroundColor = .white
                scrollView.backgroundColor = .white
            }

            // ImageResizeControllerを設定
            if imageResizeController == nil {
                imageResizeController = ImageResizeController(textStorage: textStorage, undoManager: textDocument?.undoManager)
            }
            textView.imageResizeController = imageResizeController

            // ScrollViewに設定
            scrollView.documentView = textView
            // スクロールバーを両方とも常に表示
            scrollView.hasVerticalScroller = true
            scrollView.hasHorizontalScroller = true
            scrollView.autohidesScrollers = false
            // 縦書き時は縦ルーラー、横書き時は横ルーラーを使用
            scrollView.hasHorizontalRuler = !isVerticalLayout
            scrollView.hasVerticalRuler = isVerticalLayout
            // カスタムルーラーを設定
            setupLabeledRuler(for: scrollView)
            scrollView.rulersVisible = isRulerVisible

            // 縦書き/横書きレイアウトを適用
            textView.setLayoutOrientation(isVerticalLayout ? .vertical : .horizontal)

            // lineNumberViewにtextViewを設定
            lineNumberView1?.textView = textView

            // contentView のフレーム変更を監視。selector ベースで登録し、main queue
            // への async dispatch を回避する (block 版だと notification.object が
            // NSClipView を強参照、NSClipView は documentView (NSTextView) を強参照
            // するため、書類クローズ後に block release が遅延発火 → textView の
            // 遅延 dealloc → クラッシュという経路を作っていた)。
            scrollView.contentView.postsFrameChangedNotifications = true
            NotificationCenter.default.addObserver(
                self,
                selector: #selector(handleClipViewFrameDidChange(_:)),
                name: NSView.frameDidChangeNotification,
                object: scrollView.contentView
            )

            // 選択範囲変更を監視してルーラーのキャレット位置を更新。
            // selector ベースの observer を使い、main queue への async dispatch を
            // 回避する (block 版で queue: .main を使うと、書類クローズ後に block の
            // release が遅延し notification.object 経由で textView の dealloc を
            // 引き起こしてクラッシュする原因になっていた)。
            NotificationCenter.default.addObserver(
                self,
                selector: #selector(textViewSelectionDidChange(_:)),
                name: NSTextView.didChangeSelectionNotification,
                object: textView
            )
        }

        // TextView2の設定（サブビューが2つ以上の場合のみ）
        if numberOfViews >= 2, let scrollView = scrollView2 {
            let containerInset = textDocument!.containerInset

            // 行番号ビューを設定
            setupLineNumberView(for: scrollView, lineNumberViewRef: &lineNumberView2, constraintRef: &lineNumberWidthConstraint2)

            // TextContainerを作成
            // widthTracksTextView = false で手動でサイズ管理
            let textContainerSize: NSSize
            if isVerticalLayout {
                // 縦書き: 高さ（行の長さ）をウィンドウ高さに合わせる
                let availableHeight = scrollView.contentView.frame.height
                let containerHeight = availableHeight - (containerInset.height * 2)
                textContainerSize = NSSize(width: containerHeight > 0 ? containerHeight : availableHeight, height: CGFloat.greatestFiniteMagnitude)
            } else {
                // 横書き: 幅（行の長さ）をウィンドウ幅に合わせる
                let availableWidth = scrollView.contentView.frame.width
                let containerWidth = availableWidth - (containerInset.width * 2)
                textContainerSize = NSSize(width: containerWidth > 0 ? containerWidth : availableWidth, height: CGFloat.greatestFiniteMagnitude)
            }
            let textContainer = EditorTextContainer(containerSize: textContainerSize)
            // 長い書類では、設定が済むまで組ませない (setupTextViews の最後で始める)
            if laysOutLongVerticalText { textContainer.pause = LayoutPause() }
            textContainer.widthTracksTextView = false
            textContainer.heightTracksTextView = false
            textContainer.lineFragmentPadding = 5.0

            // LayoutManagerにTextContainerを追加
            let layoutManager = layoutManagers[1]
            layoutManager.addTextContainer(textContainer)

            // TextViewを作成（画像クリック対応）
            let availableWidth = scrollView.contentView.frame.width
            let availableHeight = scrollView.contentView.frame.height
            let textViewFrame = NSRect(x: 0, y: 0, width: availableWidth, height: availableHeight)
            let textView = JeditTextView(frame: textViewFrame, textContainer: textContainer)
            textView.isEditable = !(textDocument?.presetData?.view.preventEditing ?? false)
            textView.isSelectable = true
            textView.allowsUndo = true
            // 縦書き/横書きに応じてリサイズ方向を設定
            textView.isHorizontallyResizable = isVerticalLayout
            textView.isVerticallyResizable = !isVerticalLayout
            textView.autoresizingMask = []
            // setLayoutOrientation 前に true にすると、AppKit が横書きコンテキストで
            // インスペクターバーをインストールしてしまい、後で usesInspectorBar = false
            // にしても外せなくなる (縦書き書類を開いた時にバーをオフにできない現象の原因)。
            // ここでは false に保ち、setup 完了後の updateInspectorBarVisibility() で
            // isInspectorBarVisible を反映する。
            textView.usesInspectorBar = false
            textView.usesRuler = true
            textView.usesFindBar = false
            textView.isIncrementalSearchingEnabled = true
            // textContainerInsetで左右と上下のインセットを設定
            textView.textContainerInset = containerInset
            textView.minSize = NSSize(width: 0, height: 0)
            textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
            // Document Colorsが設定されている場合はそれを使用、なければデフォルト
            let isPlainTextDoc = textDocument?.documentType == .plain
            // リッチテキスト書類の場合はisRichTextとimportsGraphicsを設定
            textView.isRichText = !isPlainTextDoc
            textView.importsGraphics = !isPlainTextDoc
            if let colors = textDocument?.presetData?.fontAndColors.colors {
                textView.backgroundColor = colors.background.nsColor
                // リッチテキストでは既存の色属性を保持するため、textColorは設定しない
                if isPlainTextDoc {
                    textView.jeditSetWholeTextAttribute(.foregroundColor, value: colors.character.nsColor)
                }
                scrollView.backgroundColor = colors.background.nsColor
            } else if isPlainTextDoc {
                // ダークモード対応（プレーンテキストのみ）
                textView.backgroundColor = .textBackgroundColor
                textView.jeditSetWholeTextAttribute(.foregroundColor, value: NSColor.textColor)
                scrollView.backgroundColor = .textBackgroundColor
            } else {
                // リッチテキストは白背景固定（文字色はユーザー設定を保持）
                textView.backgroundColor = .white
                scrollView.backgroundColor = .white
            }

            // ImageResizeControllerを設定
            if imageResizeController == nil {
                imageResizeController = ImageResizeController(textStorage: textStorage, undoManager: textDocument?.undoManager)
            }
            textView.imageResizeController = imageResizeController

            // ScrollViewに設定
            scrollView.documentView = textView
            // スクロールバーを両方とも常に表示
            scrollView.hasVerticalScroller = true
            scrollView.hasHorizontalScroller = true
            scrollView.autohidesScrollers = false
            // 縦書き時は縦ルーラー、横書き時は横ルーラーを使用
            scrollView.hasHorizontalRuler = !isVerticalLayout
            scrollView.hasVerticalRuler = isVerticalLayout
            // カスタムルーラーを設定
            setupLabeledRuler(for: scrollView)
            scrollView.rulersVisible = isRulerVisible

            // 縦書き/横書きレイアウトを適用
            textView.setLayoutOrientation(isVerticalLayout ? .vertical : .horizontal)

            // lineNumberViewにtextViewを設定
            lineNumberView2?.textView = textView

            // contentView のフレーム変更を監視。selector ベースで登録し、main queue
            // への async dispatch を回避する (block 版だと notification.object が
            // NSClipView を強参照、NSClipView は documentView (NSTextView) を強参照
            // するため、書類クローズ後に block release が遅延発火 → textView の
            // 遅延 dealloc → クラッシュという経路を作っていた)。
            scrollView.contentView.postsFrameChangedNotifications = true
            NotificationCenter.default.addObserver(
                self,
                selector: #selector(handleClipViewFrameDidChange(_:)),
                name: NSView.frameDidChangeNotification,
                object: scrollView.contentView
            )

            // 選択範囲変更を監視してルーラーのキャレット位置を更新。
            // selector ベースの observer を使い、main queue への async dispatch を
            // 回避する (block 版で queue: .main を使うと、書類クローズ後に block の
            // release が遅延し notification.object 経由で textView の dealloc を
            // 引き起こしてクラッシュする原因になっていた)。
            NotificationCenter.default.addObserver(
                self,
                selector: #selector(textViewSelectionDidChange(_:)),
                name: NSTextView.didChangeSelectionNotification,
                object: textView
            )
        }

        // TextKit 1 リスト表示バグの回避策を適用。
        // 初回ロード時のみ必要で、display mode 切替などで setupTextViews が
        // 再呼出されたときに再度走らせるとシリアライズ結果が変わり、ファイルの
        // リストマーカー表現が drift する原因になる。同じ textStorage に対して
        // 1 度だけ実行する。
        // RTFD の場合、画像データの serialize/deserialize が重いため、
        // ウィンドウ表示後に非同期で実行する。
        //
        // 重要: `textStorage` をクロージャに直接キャプチャすると、書類クローズ後
        // に block が遅延発火したとき textStorage が生き残り → textView の遅延
        // dealloc を呼んでクラッシュする。クロージャは self を弱参照、textStorage
        // はその時点で textDocument 経由で取得する。textDocument は書類クローズ
        // 時に nil になるため安全な早期 return ができる。
        DispatchQueue.main.async { [weak self] in
            guard let self,
                  let currentStorage = self.textDocument?.textStorage,
                  self.window != nil else { return }
            guard self.lastFixedListRenderingStorage !== currentStorage else { return }
            let lengthBefore = currentStorage.length
            self.fixTextListRenderingIfNeeded(in: currentStorage)
            self.lastFixedListRenderingStorage = currentStorage

            // ラウンドトリップでリストマーカーが挿入され文字数が変わった場合、
            // read() 中に貼ったブックマークのアンカーはずれている。貼り直す。
            if currentStorage.length != lengthBefore {
                self.textDocument?.reapplyAnchorAttributesAfterListFix()
            }
        }
    }

    // MARK: - TextKit 1 List Rendering Workaround

    /// TextKit 1 の NSLayoutManager が RTF/RTFD 読み込み後に NSTextList 属性を
    /// 正しくレンダリングしないバグを回避する。
    /// RTF ラウンドトリップで再適用することでリスト表示を修復する。
    /// - Parameter preservingSelection: ラウンドトリップ前の選択範囲・スクロール
    ///   位置を保存し、終了後に復元するか。ペーストの直後 (caret 位置を保ちたい
    ///   ケース) は true、初回ロードや一括書き換えでは false (余計な
    ///   setSelectedRange を発火させない)。
    func fixTextListRenderingIfNeeded(in textStorage: NSTextStorage, preservingSelection: Bool = false, pastedRange: NSRange? = nil) {
        // RTF/RTFD ドキュメントのみ対象
        guard let docType = textDocument?.documentType,
              (docType == .rtf || docType == .rtfd) else { return }
        guard textStorage.length > 0 else { return }
        // 書類クローズ中 (window / document が外れている) なら触らない。
        // setupTextViews から DispatchQueue.main.async で予約された呼び出しが
        // ティアダウン直後に発火し、deallocating 中の textView に
        // replaceCharacters(in:withRTF:) を投げて NSTextView dealloc 内で
        // クラッシュするのを防ぐ。
        guard window != nil, textDocument != nil else { return }

        // ペースト経路では貼り付けた段落範囲だけをラウンドトリップ修復する。
        // 文書全体を再エンコードしないため、図の多い RTFD でもビーチボールが出ず、
        // 範囲外の既存画像が一切触られない（サイズ破壊の根本回避）。
        if let pastedRange = pastedRange {
            fixTextListRenderingInPastedRange(pastedRange, in: textStorage, docType: docType)
            return
        }

        // textStorage にリスト属性が含まれているか確認
        var hasTextLists = false
        textStorage.enumerateAttribute(.paragraphStyle, in: NSRange(location: 0, length: textStorage.length), options: [.longestEffectiveRangeNotRequired]) { value, _, stop in
            if let style = value as? NSParagraphStyle, !style.textLists.isEmpty {
                hasTextLists = true
                stop.pointee = true
            }
        }
        guard hasTextLists else { return }

        // リスト属性を含む段落範囲だけをラウンドトリップ修復する。
        // 以前は文書全体を RTFD 化→再パースしていたため、図の多い RTFD では
        // ロード時に全画像を再エンコード／再デコードしてビーチボールになっていた。
        // リスト段落（通常はテキストのみ）だけに限定すれば、リスト外の画像は
        // 直列化対象に入らず、再エンコードも再構築も発生しない。
        let listRanges = contiguousListParagraphRanges(in: textStorage)
        // 後ろから処理（前方範囲の位置がずれないように）
        for range in listRanges.sorted(by: { $0.location > $1.location }) {
            fixTextListRenderingInPastedRange(range, in: textStorage, docType: docType,
                                              restoreSelection: preservingSelection)
        }
        // scrollView2 は同じ textStorage を共有しているため、
        // textStorage への修正は自動的に反映される（追加の処理不要）
    }

    /// 文書内で NSTextList を持つ段落の「連続した範囲」を列挙する。
    /// 隣接するリスト段落はまとめて 1 範囲にし、間に挟まる非リスト段落で区切る。
    private func contiguousListParagraphRanges(in textStorage: NSTextStorage) -> [NSRange] {
        let ns = textStorage.string as NSString
        let fullLength = ns.length
        guard fullLength > 0 else { return [] }

        var ranges: [NSRange] = []
        var runStart = -1
        var pos = 0
        while pos < fullLength {
            let paraRange = ns.paragraphRange(for: NSRange(location: pos, length: 0))
            // 空段落で無限ループしないよう前進量を確保
            let advance = max(paraRange.length, 1)

            var isList = false
            if paraRange.length > 0,
               let style = textStorage.attribute(.paragraphStyle, at: paraRange.location, effectiveRange: nil) as? NSParagraphStyle {
                isList = !style.textLists.isEmpty
            }

            if isList {
                if runStart < 0 { runStart = paraRange.location }
            } else if runStart >= 0 {
                ranges.append(NSRange(location: runStart, length: paraRange.location - runStart))
                runStart = -1
            }

            pos = paraRange.location + advance
        }
        if runStart >= 0 {
            ranges.append(NSRange(location: runStart, length: fullLength - runStart))
        }
        return ranges
    }

    /// ペーストした範囲（段落単位に拡張）だけを RTF/RTFD ラウンドトリップして
    /// NSTextList 描画を修復する。文書全体を再エンコードしないため、
    /// - 図の多い RTFD でのビーチボール（全画像の再エンコード）を回避し、
    /// - 範囲外の既存画像はそもそも直列化対象に入らないのでサイズが壊れない。
    ///
    /// 範囲内の画像サイズは「出現順」で退避→復元する。全文ファイル名照合
    /// (applyAttachmentBoundsMetadata) のような取り違えが起きないため、
    /// 貼り付けた画像自身の縦横比も保たれる。
    private func fixTextListRenderingInPastedRange(_ rawRange: NSRange, in textStorage: NSTextStorage, docType: NSAttributedString.DocumentType, restoreSelection: Bool = true) {
        guard let textView = scrollView1?.documentView as? NSTextView else { return }

        let nsString = textStorage.string as NSString
        let docLength = nsString.length
        guard docLength > 0 else { return }

        // 範囲を clamp して段落境界へ拡張
        let loc = min(max(rawRange.location, 0), docLength)
        let len = min(rawRange.length, docLength - loc)
        let targetRange = nsString.paragraphRange(for: NSRange(location: loc, length: len))
        guard targetRange.length > 0 else { return }

        // 対象範囲にリスト属性が無ければ何もしない（非リストのペーストは即時 return）
        var hasTextLists = false
        textStorage.enumerateAttribute(.paragraphStyle, in: targetRange, options: [.longestEffectiveRangeNotRequired]) { value, _, stop in
            if let style = value as? NSParagraphStyle, !style.textLists.isEmpty {
                hasTextLists = true
                stop.pointee = true
            }
        }
        guard hasTextLists else { return }

        // 範囲内の画像表示サイズを「出現順」で退避（ラウンドトリップで失われるため）
        var savedSizes: [NSSize] = []
        textStorage.enumerateAttribute(.attachment, in: targetRange, options: []) { value, _, _ in
            guard let attachment = value as? NSTextAttachment else { return }
            savedSizes.append(Self.attachmentDisplaySize(attachment))
        }

        // ラウンドトリップではリストマーカー (\t•\t) の文字数が段落ごとに増減しうるため、
        // 単純な「範囲先頭からの相対オフセット」で属性を退避すると復元位置がずれる。
        // 段落番号 + 本文先頭 (マーカー後) からのオフセットで持つ。
        let oldLayout = Self.paragraphMarkerLayout(in: textStorage, range: targetRange)

        // 範囲内のアンカー属性を退避。
        // ブックマークのアンカーは段落全体（マーカー含む）に付くため、
        // 長さもマーカー長の増減で変わる。始点・終点の両方を段落基準で持つ。
        var savedAnchors: [(start: ParagraphAnchoredOffset, end: ParagraphAnchoredOffset, uuid: String)] = []
        textStorage.enumerateAttribute(.anchor, in: targetRange, options: []) { value, attrRange, _ in
            if let uuid = value as? String {
                let s = Self.anchoredOffset(for: attrRange.location - targetRange.location, in: oldLayout)
                let e = Self.anchoredOffset(for: NSMaxRange(attrRange) - targetRange.location, in: oldLayout)
                savedAnchors.append((s, e, uuid))
            }
        }

        #if JEDIT_PRO
        // ルビ・傍点属性を退避。
        // RTF/RTFD のシリアライズはこれらのカスタム属性を保存しないため、
        // 退避しないとリスト段落に付けたルビ・傍点がラウンドトリップで消える。
        // （記法文字は読み込み時に既に除去済みなので、消えると復元手段がない）
        var savedRubyBouten: [(anchor: ParagraphAnchoredOffset, length: Int,
                               key: NSAttributedString.Key, value: Any)] = []
        for key in [AozoraRubyParser.rubyAnnotationKey,
                    AozoraBoutenParser.boutenAttributeKey,
                    AozoraBoutenParser.boutenLeftAttributeKey] {
            textStorage.enumerateAttribute(key, in: targetRange, options: []) { value, attrRange, _ in
                guard let value = value else { return }
                let a = Self.anchoredOffset(for: attrRange.location - targetRange.location, in: oldLayout)
                savedRubyBouten.append((a, attrRange.length, key, value))
            }
        }
        #endif

        // 選択範囲・スクロール位置を退避（ラウンドトリップで caret が末尾に飛ぶ）。
        // 初回ロード経路 (restoreSelection=false) では余分な setSelectedRange を
        // 発火させると selection 通知が遅延 dispatch され書類クローズ時のクラッシュを
        // 誘発するため、退避・復元自体を行わない。
        let textView2 = restoreSelection ? scrollView2?.documentView as? NSTextView : nil
        let savedSel1 = restoreSelection ? textView.selectedRange() : nil
        let savedSel2 = textView2?.selectedRange()
        let savedVisible1 = restoreSelection ? textView.visibleRect : nil
        let savedVisible2 = textView2?.visibleRect

        // 対象範囲のみをラウンドトリップ
        do {
            if docType == .rtfd {
                let data = try textStorage.data(from: targetRange, documentAttributes: [
                    .documentType: NSAttributedString.DocumentType.rtfd
                ])
                // 書き出したものを読み直すと割合の表の幅が 2.5 倍になるので、読む前に直す (RTFPercentWidth)
                textView.replaceCharacters(in: targetRange, withRTFD: RTFPercentWidth.corrected(flatRTFD: data))
            } else {
                let data = try textStorage.data(from: targetRange, documentAttributes: [
                    .documentType: NSAttributedString.DocumentType.rtf
                ])
                textView.replaceCharacters(in: targetRange, withRTF: RTFPercentWidth.corrected(rtf: data))
            }
        } catch {
            #if DEBUG
            Swift.print("fixTextListRenderingInPastedRange: round-trip failed: \(error)")
            #endif
            return
        }

        // ラウンドトリップ後の新しい範囲長 = 文書長の増減を範囲長へ反映
        let newRangeLength = max(0, textStorage.length - (docLength - targetRange.length))
        let newRange = NSRange(location: targetRange.location, length: newRangeLength)

        // 範囲内の画像セルを ResizableImageAttachmentCell へ復元し、退避サイズを再適用
        if !savedSizes.isEmpty {
            restoreAttachmentSizesInOrder(savedSizes, in: newRange, textStorage: textStorage)
        }

        // ラウンドトリップ後の段落・マーカー構成（退避した位置を写す先）
        let newLayout = Self.paragraphMarkerLayout(in: textStorage, range: newRange)

        // アンカー属性を復元
        if !savedAnchors.isEmpty {
            textStorage.beginEditing()
            for anchor in savedAnchors {
                guard let start = Self.resolveOffset(anchor.start, in: newLayout),
                      let end = Self.resolveOffset(anchor.end, in: newLayout),
                      end > start else { continue }
                let r = NSRange(location: newRange.location + start, length: end - start)
                if r.location >= 0, r.location + r.length <= textStorage.length {
                    textStorage.addAttribute(.anchor, value: anchor.uuid, range: r)
                }
            }
            textStorage.endEditing()
        }

        #if JEDIT_PRO
        // ルビ・傍点属性を復元
        if !savedRubyBouten.isEmpty {
            textStorage.beginEditing()
            for entry in savedRubyBouten {
                guard let offset = Self.resolveOffset(entry.anchor, in: newLayout) else { continue }
                let r = NSRange(location: newRange.location + offset, length: entry.length)
                if r.location >= 0, r.location + r.length <= textStorage.length {
                    textStorage.addAttribute(entry.key, value: entry.value, range: r)
                }
            }
            textStorage.endEditing()
        }
        #endif

        // 選択範囲・スクロール位置を復元（clamp）。restoreSelection=false の
        // ロード経路では何もしない（上記理由によるクラッシュ回避）。
        if restoreSelection {
            let finalLength = textStorage.length
            let clamp: (NSRange) -> NSRange = { sel in
                let l = min(sel.location, finalLength)
                return NSRange(location: l, length: min(sel.length, finalLength - l))
            }
            if let savedSel1 {
                textView.setSelectedRange(clamp(savedSel1))
            }
            if let savedVisible1 {
                textView.scrollToVisible(savedVisible1)
            }
            if let textView2, let savedSel2, let savedVisible2 {
                textView2.setSelectedRange(clamp(savedSel2))
                textView2.scrollToVisible(savedVisible2)
            }
        }
    }

    // MARK: - リストラウンドトリップ用の位置マッピング

    /// ラウンドトリップを跨いで属性位置を保持するための座標。
    /// 「範囲内の何段落目の、どこから何文字目か」で表す。
    ///
    /// 基準はマーカーの前後どちらを指していたかで変える:
    /// - マーカー内・段落先頭 (ブックマークのアンカーは段落全体に付くのでこちら)
    ///   → 段落先頭基準。マーカー長が変わってもマーカーの内側に留まる。
    /// - 本文中 (ルビ・傍点はこちら)
    ///   → 本文先頭 (マーカーの直後) 基準。マーカー長の増減に影響されない。
    struct ParagraphAnchoredOffset {
        let paragraphIndex: Int
        let offset: Int
        /// true = 段落先頭基準、false = 本文先頭基準
        let fromParagraphStart: Bool
    }

    /// 範囲内の各段落について「範囲先頭からの開始位置」と「リストマーカーの文字数」を返す。
    /// マーカーは normalizeListMarkerAttributes と同じ `\t + 任意 + \t` パターンで判定する。
    private static func paragraphMarkerLayout(in textStorage: NSTextStorage,
                                              range: NSRange) -> [(start: Int, markerLength: Int)] {
        let ns = textStorage.string as NSString
        let docLength = ns.length
        let loc = min(max(range.location, 0), docLength)
        let len = min(range.length, docLength - loc)
        guard len > 0 else { return [] }

        var layout: [(start: Int, markerLength: Int)] = []
        var pos = loc
        while pos < loc + len {
            let paraRange = ns.paragraphRange(for: NSRange(location: pos, length: 0))
            let text = ns.substring(with: paraRange)

            // 先頭が \t で、2 つ目の \t が見つかればそこまでがマーカー
            var markerLength = 0
            if text.hasPrefix("\t"),
               let second = text.dropFirst().firstIndex(of: "\t") {
                markerLength = text.distance(from: text.startIndex, to: second) + 1
            }

            layout.append((paraRange.location - loc, markerLength))
            pos = paraRange.location + max(paraRange.length, 1)
        }
        return layout
    }

    /// 範囲先頭からの絶対オフセットを、段落基準の座標へ変換する。
    private static func anchoredOffset(for offset: Int,
                                       in layout: [(start: Int, markerLength: Int)]) -> ParagraphAnchoredOffset {
        // offset を含む段落 = start が offset 以下である最後の段落
        var index = 0
        for (i, para) in layout.enumerated() where para.start <= offset {
            index = i
        }
        guard index < layout.count else {
            return ParagraphAnchoredOffset(paragraphIndex: 0, offset: offset, fromParagraphStart: true)
        }
        let para = layout[index]
        let bodyStart = para.start + para.markerLength
        if offset <= bodyStart {
            // 段落先頭〜マーカー内。段落先頭基準で保持する。
            return ParagraphAnchoredOffset(paragraphIndex: index,
                                           offset: offset - para.start,
                                           fromParagraphStart: true)
        }
        return ParagraphAnchoredOffset(paragraphIndex: index,
                                       offset: offset - bodyStart,
                                       fromParagraphStart: false)
    }

    /// 段落基準の座標を、新しい範囲先頭からの絶対オフセットへ戻す。
    /// 段落数が変わっていて対応段落が無い場合は nil（= 復元をあきらめる）。
    private static func resolveOffset(_ anchor: ParagraphAnchoredOffset,
                                      in layout: [(start: Int, markerLength: Int)]) -> Int? {
        guard anchor.paragraphIndex >= 0, anchor.paragraphIndex < layout.count else { return nil }
        let para = layout[anchor.paragraphIndex]
        if anchor.fromParagraphStart {
            // マーカー長が縮んだ場合に本文へ食い込まないよう clamp
            return para.start + min(anchor.offset, para.markerLength)
        }
        return para.start + para.markerLength + anchor.offset
    }

    /// 添付の現在の表示サイズを求める（bounds 優先 → セル cellSize → 画像本来サイズ）。
    private static func attachmentDisplaySize(_ attachment: NSTextAttachment) -> NSSize {
        if attachment.bounds.size.width > 0 && attachment.bounds.size.height > 0 {
            return attachment.bounds.size
        }
        if let cell = attachment.attachmentCell as? NSTextAttachmentCell {
            let size = cell.cellSize
            if size.width > 0 && size.height > 0 {
                return size
            }
        }
        if let image = attachment.image, image.size.width > 0 && image.size.height > 0 {
            return image.size
        }
        if let fileWrapper = attachment.fileWrapper, fileWrapper.isRegularFile,
           let data = fileWrapper.regularFileContents, let image = NSImage(data: data),
           image.size.width > 0 && image.size.height > 0 {
            return image.size
        }
        return .zero
    }

    /// 範囲内の画像添付を出現順に走査し、退避サイズ（savedSizes[i]）を i 番目に再適用する。
    /// ラウンドトリップ後は既定の NSTextAttachmentCell（灰色枠）になるため、
    /// ResizableImageAttachmentCell へ差し替えてサイズと縦書き対応も同時に復元する。
    private func restoreAttachmentSizesInOrder(_ savedSizes: [NSSize], in range: NSRange, textStorage: NSTextStorage) {
        var targets: [(range: NSRange, size: NSSize)] = []
        var index = 0
        let safeRange = NSRange(location: range.location,
                                length: min(range.length, textStorage.length - range.location))
        textStorage.enumerateAttribute(.attachment, in: safeRange, options: []) { value, attrRange, _ in
            guard value is NSTextAttachment else { return }
            if index < savedSizes.count {
                let size = savedSizes[index]
                if size.width > 0 && size.height > 0 {
                    targets.append((attrRange, size))
                }
            }
            index += 1
        }

        guard !targets.isEmpty else { return }

        // 後ろから差し替え（位置ずれ防止）
        let sorted = targets.sorted { $0.range.location > $1.range.location }
        textStorage.beginEditing()
        for target in sorted {
            let attrs = textStorage.attributes(at: target.range.location, effectiveRange: nil)
            guard let attachment = attrs[.attachment] as? NSTextAttachment else { continue }

            // 画像を取得（既存セル → image → fileWrapper の順）
            var image: NSImage? = (attachment.attachmentCell as? NSTextAttachmentCell)?.image ?? attachment.image
            if image == nil, let fw = attachment.fileWrapper, fw.isRegularFile,
               let data = fw.regularFileContents {
                image = NSImage(data: data)
            }
            guard let img = image else { continue }

            let newAttachment = NSTextAttachment()
            newAttachment.fileWrapper = attachment.fileWrapper
            newAttachment.bounds = CGRect(origin: .zero, size: target.size)
            newAttachment.attachmentCell = ResizableImageAttachmentCell(image: img, displaySize: target.size)

            var newAttrs = attrs
            newAttrs[.attachment] = newAttachment
            let attachmentString = NSAttributedString(string: "\u{FFFC}", attributes: newAttrs)
            textStorage.replaceCharacters(in: target.range, with: attachmentString)
        }
        textStorage.endEditing()
    }

    /// 行番号ビューをセットアップ
    func setupLineNumberView(for scrollView: NSScrollView, lineNumberViewRef: inout LineNumberView?, constraintRef: inout NSLayoutConstraint?) {
        // 既存の行番号ビューを削除
        lineNumberViewRef?.removeFromSuperview()
        lineNumberViewRef = nil
        constraintRef = nil

        guard lineNumberMode != .none,
              let parentView = scrollView.superview else { return }

        // ScrollViewの既存の制約を削除
        let scrollViewConstraints = parentView.constraints.filter { constraint in
            (constraint.firstItem as? NSView) === scrollView || (constraint.secondItem as? NSView) === scrollView
        }
        NSLayoutConstraint.deactivate(scrollViewConstraints)

        // 行番号ビューを作成
        let lineNumberView = LineNumberView(frame: .zero)
        lineNumberView.lineNumberMode = lineNumberMode
        lineNumberView.isVerticalLayout = isVerticalLayout
        lineNumberView.translatesAutoresizingMaskIntoConstraints = false
        parentView.addSubview(lineNumberView)

        // ScrollViewのAuto Layout制約を再設定
        scrollView.translatesAutoresizingMaskIntoConstraints = false

        if isVerticalLayout {
            // 縦書き時は行番号ビューを上部に配置
            let heightConstraint = lineNumberView.heightAnchor.constraint(equalToConstant: lineNumberView.currentHeight)
            NSLayoutConstraint.activate([
                lineNumberView.leadingAnchor.constraint(equalTo: parentView.leadingAnchor),
                lineNumberView.trailingAnchor.constraint(equalTo: parentView.trailingAnchor),
                lineNumberView.topAnchor.constraint(equalTo: parentView.topAnchor),
                heightConstraint
            ])

            // ScrollViewの制約を更新（行番号ビューの下側に配置）
            NSLayoutConstraint.activate([
                scrollView.leadingAnchor.constraint(equalTo: parentView.leadingAnchor),
                scrollView.trailingAnchor.constraint(equalTo: parentView.trailingAnchor),
                scrollView.topAnchor.constraint(equalTo: lineNumberView.bottomAnchor),
                scrollView.bottomAnchor.constraint(equalTo: parentView.bottomAnchor)
            ])

            constraintRef = heightConstraint
        } else {
            // 横書き時は行番号ビューを左側に配置
            let widthConstraint = lineNumberView.widthAnchor.constraint(equalToConstant: lineNumberView.currentWidth)
            NSLayoutConstraint.activate([
                lineNumberView.leadingAnchor.constraint(equalTo: parentView.leadingAnchor),
                lineNumberView.topAnchor.constraint(equalTo: parentView.topAnchor),
                lineNumberView.bottomAnchor.constraint(equalTo: parentView.bottomAnchor),
                widthConstraint
            ])

            // ScrollViewの制約を更新（行番号ビューの右側に配置）
            NSLayoutConstraint.activate([
                scrollView.leadingAnchor.constraint(equalTo: lineNumberView.trailingAnchor),
                scrollView.trailingAnchor.constraint(equalTo: parentView.trailingAnchor),
                scrollView.topAnchor.constraint(equalTo: parentView.topAnchor),
                scrollView.bottomAnchor.constraint(equalTo: parentView.bottomAnchor)
            ])

            constraintRef = widthConstraint
        }

        lineNumberViewRef = lineNumberView
    }

    private func setupPageMode(with textStorage: NSTextStorage) {
        // splitViewの表示されているサブビューの数を取得
        guard let splitView = splitView else { return }
        let visibleSubviews = splitView.subviews.filter { !$0.isHidden }
        let numberOfViews = visibleSubviews.count

        // 推定ページ数を計算（1ページあたりの文字数を概算）
        let charsPerPage = 1000
        var estimatedPages = max(1, (textStorage.length + charsPerPage - 1) / charsPerPage)
        // 長い書類では何百ページにもなり、作るだけで 1 秒以上かかるので、組みながら要る分だけ作る
        if isLayingOutLongText { estimatedPages = min(estimatedPages, 8) }

        // 必要な数のLayoutManagerを作成（不可視文字表示対応）
        // editorFactory 経由で Pro ビルドでは RubyLayoutManager を返す。
        var layoutManagers: [InvisibleCharacterLayoutManager] = []
        for _ in 0..<numberOfViews {
            let layoutManager = InvisibleCharacterLayoutManager.editorFactory()
            layoutManager.invisibleCharacterOptions = invisibleCharacterOptions
            // 横書きは非連続レイアウトでパフォーマンスを稼ぐ。縦書きでは使わない
            // (理由は applyNonContiguousLayoutPolicy() 参照)。
            layoutManager.allowsNonContiguousLayout = !isVerticalLayout
            layoutManagers.append(layoutManager)
        }

        // TextView1の設定（常に設定）
        if numberOfViews >= 1, let scrollView = scrollView1 {
            let layoutManager = layoutManagers[0]
            layoutManager1 = layoutManager

            // デバッグ: printInfo の値を出力
            #if DEBUG
            if let printInfo = textDocument?.printInfo {
                Swift.print("=== Page Setup Debug ===")
                Swift.print("paperSize: \(printInfo.paperSize)")
                Swift.print("orientation: \(printInfo.orientation.rawValue) (0=portrait, 1=landscape)")
                Swift.print("topMargin: \(printInfo.topMargin)")
                Swift.print("bottomMargin: \(printInfo.bottomMargin)")
                Swift.print("leftMargin: \(printInfo.leftMargin)")
                Swift.print("rightMargin: \(printInfo.rightMargin)")
                Swift.print("Computed pageWidth: \(pageWidth)")
                Swift.print("Computed pageHeight: \(pageHeight)")
                Swift.print("========================")
            }
            #endif

            // MultiplePageViewを作成
            let initialFrame = NSRect(x: 0, y: 0, width: pageWidth, height: pageHeight)
            let pagesView = MultiplePageView(frame: initialFrame)
            pagesView.pageWidth = pageWidth
            pagesView.pageHeight = pageHeight
            pagesView.pageMargin = pageMargin
            pagesView.printScale = pagePrintScale
            // 個別マージンを設定（printInfoから取得）
            pagesView.topMargin = pageTopMargin
            pagesView.bottomMargin = pageBottomMargin
            pagesView.leftMargin = pageLeftMargin
            pagesView.rightMargin = pageRightMargin
            pagesView.pageSeparatorHeight = pageSpacing
            pagesView.isVerticalLayout = isVerticalLayout
            pagesView.documentName = textDocument?.displayName ?? ""
            pagesView.isPlainText = textDocument?.documentType == .plain
            pagesView.lineNumberMode = lineNumberMode
            pagesView.layoutManager = layoutManager
            // ヘッダー・フッターのAttributedStringを設定
            configureHeaderFooter(for: pagesView)
            scrollView.documentView = pagesView
            pagesView1 = pagesView

            // ScrollViewの設定
            scrollView.hasVerticalScroller = true
            scrollView.hasHorizontalScroller = true
            // 縦書き時は縦ルーラー、横書き時は横ルーラーを使用
            scrollView.hasHorizontalRuler = !isVerticalLayout
            scrollView.hasVerticalRuler = isVerticalLayout
            // カスタムルーラーを設定
            setupLabeledRuler(for: scrollView)
            scrollView.rulersVisible = isRulerVisible
            scrollView.autohidesScrollers = false

            // 推定ページ数分のTextContainerを一度に作成
            createAllPages(count: estimatedPages, for: layoutManager, in: scrollView, target: .scrollView1)

            // デリゲートを設定（追加ページが必要な場合のみ使用）
            layoutManager.delegate = self
        }

        // TextView2の設定（サブビューが2つ以上の場合のみ）
        if numberOfViews >= 2, let scrollView = scrollView2 {
            let layoutManager = layoutManagers[1]
            layoutManager2 = layoutManager

            // MultiplePageViewを作成
            let initialFrame = NSRect(x: 0, y: 0, width: pageWidth, height: pageHeight)
            let pagesView = MultiplePageView(frame: initialFrame)
            pagesView.pageWidth = pageWidth
            pagesView.pageHeight = pageHeight
            pagesView.pageMargin = pageMargin
            pagesView.printScale = pagePrintScale
            // 個別マージンを設定（printInfoから取得）
            pagesView.topMargin = pageTopMargin
            pagesView.bottomMargin = pageBottomMargin
            pagesView.leftMargin = pageLeftMargin
            pagesView.rightMargin = pageRightMargin
            pagesView.pageSeparatorHeight = pageSpacing
            pagesView.isVerticalLayout = isVerticalLayout
            pagesView.documentName = textDocument?.displayName ?? ""
            pagesView.isPlainText = textDocument?.documentType == .plain
            pagesView.lineNumberMode = lineNumberMode
            pagesView.layoutManager = layoutManager
            // ヘッダー・フッターのAttributedStringを設定
            configureHeaderFooter(for: pagesView)
            scrollView.documentView = pagesView
            pagesView2 = pagesView

            // ScrollViewの設定
            scrollView.hasVerticalScroller = true
            scrollView.hasHorizontalScroller = true
            // 縦書き時は縦ルーラー、横書き時は横ルーラーを使用
            scrollView.hasHorizontalRuler = !isVerticalLayout
            scrollView.hasVerticalRuler = isVerticalLayout
            // カスタムルーラーを設定
            setupLabeledRuler(for: scrollView)
            scrollView.rulersVisible = isRulerVisible
            scrollView.autohidesScrollers = false

            // 推定ページ数分のTextContainerを一度に作成
            createAllPages(count: estimatedPages, for: layoutManager, in: scrollView, target: .scrollView2)

            // デリゲートを設定（追加ページが必要な場合のみ使用）
            layoutManager.delegate = self
        }

        // scrollViewとpagesViewを即座に表示
        if let scrollView = scrollView1, let pagesView = pagesView1 {
            scrollView.needsLayout = true
            scrollView.layoutSubtreeIfNeeded()
            pagesView.needsDisplay = true
            pagesView.displayIfNeeded()
        }
        if let scrollView = scrollView2, let pagesView = pagesView2 {
            scrollView.needsLayout = true
            scrollView.layoutSubtreeIfNeeded()
            pagesView.needsDisplay = true
            pagesView.displayIfNeeded()
        }

        // ウィンドウを更新
        self.window?.displayIfNeeded()

        // UIを更新してから、レイアウトを開始（遅延実行）
        let longLayout = self.longLayout
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in
            guard let self = self else { return }

            // 長い書類は、ページを足しながら少しずつ組む
            if let longLayout {
                guard longLayout === self.longLayout else { return }
                for layoutManager in [self.layoutManager1, self.layoutManager2].compactMap({ $0 }) {
                    textStorage.addLayoutManager(layoutManager)
                }
                self.startLongLayout(after: 0)
                return
            }

            // layoutManager1にTextStorageを追加
            if let layoutManager = self.layoutManager1 {
                textStorage.addLayoutManager(layoutManager)

                // 全テキストのレイアウトを強制（動的ページ追加のトリガーに必要）
                let fullRange = NSRange(location: 0, length: textStorage.length)
                layoutManager.ensureLayout(forCharacterRange: fullRange)

                // 行番号表示のため再描画
                self.pagesView1?.needsDisplay = true
            }

            // layoutManager2にTextStorageを追加（スプリット時のみ）
            if let layoutManager = self.layoutManager2 {
                textStorage.addLayoutManager(layoutManager)

                // 全テキストのレイアウトを強制（動的ページ追加のトリガーに必要）
                let fullRange = NSRange(location: 0, length: textStorage.length)
                layoutManager.ensureLayout(forCharacterRange: fullRange)

                // 行番号表示のため再描画
                self.pagesView2?.needsDisplay = true
            }

            // 縦書き時は右端（1ページ目）にスクロール（レイアウト完了後に実行）
            if self.isVerticalLayout {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in
                    guard let self = self else { return }
                    self.scrollToFirstPageForVerticalLayout()
                }
            }
        }
    }

    /// MultiplePageViewにヘッダー・フッターを設定
    private func configureHeaderFooter(for pagesView: MultiplePageView) {
        guard let document = textDocument else { return }

        // ヘッダー・フッターのAttributedStringを取得
        if let headerFooterData = document.presetData?.headerFooter {
            // ヘッダー
            if let headerData = headerFooterData.headerRTFData {
                pagesView.headerAttributedString = NewDocData.HeaderFooterData.attributedString(from: headerData)
            }
            // フッター
            if let footerData = headerFooterData.footerRTFData {
                pagesView.footerAttributedString = NewDocData.HeaderFooterData.attributedString(from: footerData)
            }
        }

        // ヘッダー・フッター用のコンテキスト情報を設定
        pagesView.filePath = document.fileURL?.path
        pagesView.dateModified = document.fileModificationDate
        pagesView.documentProperties = document.presetData?.properties

        // ヘッダー・フッター・背景色を設定
        let colors = document.presetData?.fontAndColors.colors
        pagesView.headerColor = colors?.header.nsColor
        pagesView.footerColor = colors?.footer.nsColor
        // マージン（用紙）の背景色を設定
        pagesView.documentBackgroundColor = colors?.background.nsColor ?? .textBackgroundColor
    }

    /// ヘッダー・フッターの設定を更新
    /// presetDataが変更されたときに呼び出す
    func updateHeaderFooter() {
        if let pagesView = pagesView1 {
            configureHeaderFooter(for: pagesView)
            pagesView.needsDisplay = true
        }
        if let pagesView = pagesView2 {
            configureHeaderFooter(for: pagesView)
            pagesView.needsDisplay = true
        }
    }

    /// 次の 1 回だけ、縦書きページ表示の「先頭ページへスクロール」を止める。
    /// 分割操作で表示位置を引き継ぐとき、引き継いだ位置を上書きされないために使う。
    func skipNextScrollToFirstPageForVerticalLayout() {
        isRestoringInitialScrollPosition = true
    }

    /// 縦書き時に1ページ目（右端）にスクロール
    func scrollToFirstPageForVerticalLayout() {
        // 初期オープンでスクロール位置を復元する場合は、先頭ページへの自動スクロールで
        // 復元位置を上書きしないよう1回だけスキップする。復元は全ページ確定後の
        // レイアウトデリゲート（applyPendingScrollPosition）が行う。
        if isRestoringInitialScrollPosition {
            isRestoringInitialScrollPosition = false
            return
        }
        if let scrollView = scrollView1, let pagesView = pagesView1 {
            let maxX = max(0, pagesView.frame.width - scrollView.contentView.bounds.width)
            scrollView.contentView.scroll(to: NSPoint(x: maxX, y: 0))
            scrollView.reflectScrolledClipView(scrollView.contentView)
        }
        if let scrollView = scrollView2, let pagesView = pagesView2, !scrollView.isHidden {
            let maxX = max(0, pagesView.frame.width - scrollView.contentView.bounds.width)
            scrollView.contentView.scroll(to: NSPoint(x: maxX, y: 0))
            scrollView.reflectScrolledClipView(scrollView.contentView)
        }
    }

    /// 指定された数のページを一度に作成
    func createAllPages(count: Int, for layoutManager: NSLayoutManager, in scrollView: NSScrollView, target: ScrollViewTarget) {
        switch target {
        case .scrollView1:
            textContainers1.removeAll()
            textViews1.removeAll()
        case .scrollView2:
            textContainers2.removeAll()
            textViews2.removeAll()
        }
        createPages(count: count, for: layoutManager, in: scrollView, target: target)
    }

    /// いまあるページの後ろに、指定された数のページを作る
    func createPages(count: Int, for layoutManager: NSLayoutManager, in scrollView: NSScrollView, target: ScrollViewTarget) {
        let firstPage = target == .scrollView1 ? textContainers1.count : textContainers2.count
        var textContainers: [NSTextContainer] = []
        var textViews: [NSTextView] = []
        let pagesView: MultiplePageView?

        switch target {
        case .scrollView1:
            pagesView = pagesView1
        case .scrollView2:
            pagesView = pagesView2
        }

        guard let pagesView = pagesView else { return }

        // 縦書き時の右から左配置のために、先にページ数を設定
        pagesView.setNumberOfPages(firstPage + count)

        let textContainerSize = pagesView.documentSizeInPage

        // ImageResizeControllerを確保
        if imageResizeController == nil, let textStorage = layoutManager.textStorage {
            imageResizeController = ImageResizeController(textStorage: textStorage, undoManager: textDocument?.undoManager)
        }

        // すべてのページを一度に作成
        for pageIndex in firstPage..<(firstPage + count) {
            // TextContainerを作成
            let textContainer = PageTextContainer(containerSize: textContainerSize)
            textContainer.widthTracksTextView = false
            textContainer.heightTracksTextView = false

            // TextViewを作成（画像クリック対応）
            let documentRect = pagesView.documentRect(forPageNumber: pageIndex)
            let textView = JeditTextView(frame: documentRect, textContainer: textContainer)
            textView.isHorizontallyResizable = false
            textView.isVerticallyResizable = false
            textView.autoresizingMask = []
            textView.textContainerInset = NSSize(width: 0, height: 0)
            textView.minSize = NSSize(width: 0, height: 0)
            textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
            // 縦書き/横書きレイアウトを適用
            textView.setLayoutOrientation(isVerticalLayout ? .vertical : .horizontal)
            // ImageResizeControllerを設定
            textView.imageResizeController = imageResizeController
            // ページ設定のスケールを反映（frame は物理サイズ、bounds は論理サイズ）
            applyPrintScale(to: textView, pagesView: pagesView)
            pagesView.addSubview(textView)

            // LayoutManagerにTextContainerを追加。追加したあとにテキストビューの設定を変えたり
            // pagesView に載せたりすると、そのたびに描き直す範囲を全ページから探すので、何百ページもある
            // 書類ではページを作るだけで何秒もかかる。用意が済んでから追加する。
            layoutManager.addTextContainer(textContainer)
            // 2 ページ目からは、追加したときにテキストビューの枠が整数に丸められるので、元に戻す
            if textView.frame != documentRect {
                textView.frame = documentRect
                applyPrintScale(to: textView, pagesView: pagesView)
            }

            // 次の設定は、同じ layoutManager のテキストビューがすべて共有する (あとのページは追加したときに
            // 引き継ぐ)。設定するたびに全ページへ配られるので、1 ページ目にだけ行う。
            if pageIndex == 0 {
                textView.isEditable = !(textDocument?.presetData?.view.preventEditing ?? false)
                textView.isSelectable = true
                textView.allowsUndo = true
                // リッチテキスト書類の場合はisRichTextとimportsGraphicsを設定
                let isPlainTextPage = textDocument?.documentType == .plain
                textView.isRichText = !isPlainTextPage
                textView.importsGraphics = !isPlainTextPage
                // 書類の色設定（背景色・キャレット・選択色）を反映
                applyDocumentColors(toNewPageTextView: textView)
                // usesInspectorBar を向きの設定より前に true にすると、AppKit が横書きコンテキストで
                // インスペクターバーをインストールしてしまい、後で usesInspectorBar = false
                // にしても外せなくなる (縦書き書類を開いた時にバーをオフにできない現象の原因)。
                // ここでは false に保ち、setup 完了後の updateInspectorBarVisibility() で
                // isInspectorBarVisible を反映する。
                textView.usesInspectorBar = false
                textView.usesRuler = true
                textView.usesFindBar = false
                textView.isIncrementalSearchingEnabled = true
            }

            textContainers.append(textContainer)
            textViews.append(textView)
        }

        // 配列をプロパティに保存
        switch target {
        case .scrollView1:
            textContainers1 += textContainers
            textViews1 += textViews
        case .scrollView2:
            textContainers2 += textContainers
            textViews2 += textViews
        }

        // 各テキストビューの選択範囲変更を監視 (selector ベース、main queue への
        // async dispatch 回避)。
        for textView in textViews {
            NotificationCenter.default.addObserver(
                self,
                selector: #selector(textViewSelectionDidChange(_:)),
                name: NSTextView.didChangeSelectionNotification,
                object: textView
            )
        }
    }

    // MARK: - Zoom Actions

    // 倍率を変えても、表示領域の上端 (縦書きは右端) にあった行を同じ位置に保つ
    // (performZoomKeepingTopLine 参照)。

    @IBAction func zoomIn(_ sender: Any?) {
        performZoomKeepingTopLine {
            scrollView1?.zoomIn()
            scrollView2?.zoomIn()
        }
        updatePresetDataScale()
    }

    @IBAction func zoomOut(_ sender: Any?) {
        performZoomKeepingTopLine {
            scrollView1?.zoomOut()
            scrollView2?.zoomOut()
        }
        updatePresetDataScale()
    }

    @IBAction func resetZoom(_ sender: Any?) {
        performZoomKeepingTopLine {
            scrollView1?.resetZoom()
            scrollView2?.resetZoom()
        }
        updatePresetDataScale()
    }

    /// presetData のスケールを更新
    func updatePresetDataScale() {
        guard let scale = scrollView1?.magnification,
              let currentScale = textDocument?.presetData?.view.scale else { return }

        // 実質同値なら何もしない。
        // 書類を開く時に applyPresetData が保存済みスケールを setZoomLevel で適用すると
        // magnificationDidChange 通知経由でここに到達するが、その場合 scale は
        // presetData の値と同一。無条件に markDocumentAsEdited() すると「開いただけで
        // 編集済み」になる。これは finishInitialLoading の changeCleared とのレースで、
        // マシンによっては編集済みが残る (TestFlight ユーザーの「ヘルプが編集済みで
        // 開く」問題の実犯。ズーム倍率 1.0 以外を保存した書類すべてで起こりうる)。
        guard abs(currentScale - scale) > 0.0001 else { return }

        textDocument?.presetData?.view.scale = scale
        markDocumentAsEdited()
    }

    // MARK: - Split View Actions — see EditorWindowController+SplitView.swift
    // MARK: - Display Mode Actions — see EditorWindowController+DisplayMode.swift
    // MARK: - Line Wrap Mode Actions — see EditorWindowController+DisplayMode.swift
    // MARK: - Word Wrapping Actions — see EditorWindowController+DisplayMode.swift


    // MARK: - Line Number Actions — see EditorWindowController+ViewConfig.swift
    // MARK: - Ruler Actions — see EditorWindowController+ViewConfig.swift
    // MARK: - Caret Position Indicator — see EditorWindowController+ViewConfig.swift
    // MARK: - Invisible Character Actions — see EditorWindowController+ViewConfig.swift
    // MARK: - Plain/Rich Text Toggle — see EditorWindowController+ViewConfig.swift
    // MARK: - Layout Orientation Actions — see EditorWindowController+ViewConfig.swift

    // MARK: - Toolbar Customization — see EditorWindowController+Toolbar.swift
    // MARK: - Inspector Bar Actions — see EditorWindowController+Toolbar.swift

    // MARK: - Pagination Methods — see EditorWindowController+DisplayMode.swift

    // MARK: - Text View Size Management

    /// NSClipView の frameDidChangeNotification ハンドラ (selector ベース)。
    /// notification.object から clipView を取得し、その親 NSScrollView を解決して
    /// updateTextViewSize に渡す。
    @objc internal func handleClipViewFrameDidChange(_ notification: Notification) {
        guard let clipView = notification.object as? NSClipView,
              let scrollView = clipView.enclosingScrollView else { return }
        updateTextViewSize(for: scrollView)
    }

    /// 縦書きで textView のレイアウトが暗黙的に変動 (保存処理、ルビ属性追加で
    /// 行高変化、等) した直後にだけ呼ぶレイアウト修復処理。
    ///
    /// 経緯: 縦書きの連続モードで Cmd+S 直後、textView の右半分 (= 古い表示
    /// 領域側) が白紙になる現象に対応するために導入した。updateTextViewSize は
    /// `max(textView.frame.width, ...)` で縮みを防ぐ設計なので、保存時に
    /// layoutManager 側の状態が変わって textView が描画されなくなったケースを
    /// 単独では救えない。ウィンドウリサイズで直る = AppKit のレイアウトパスが
    /// 走れば直るため、同等の効果を得るために layoutManager を明示的に再
    /// レイアウトしてから textView を再描画する。
    ///
    /// 同じ症状は「縦書きでルビを追加すると、ルビ分の行高が増えるのに
    /// textView frame が追従せず右側に空行が出る」ケースでも発生するので、
    /// Pro のルビ追加/削除フローからもこの関数を呼ぶ。
    ///
    /// 横書きでは元々この症状が発生しないため isVerticalLayout でガード。
    /// また、`scroll(to: savedOrigin)` で位置復元すると、invalidate → ensureLayout
    /// の最中に textView frame が一時的に縮み、savedOrigin が現コンテンツサイズに
    /// クランプされて意図しない場所 (中央や文末付近) にスクロールしてしまう。
    /// そのため、カーソル位置 (selectedRange) を anchor にして scrollRangeToVisible
    /// で再可視化する方式に変える。JeditTextView の override 側で「既に見えていれば
    /// no-op」になるため、ユーザが編集していなければ実質スクロールしない。
    /// 連続モード以外 (ページ表示等) では documentView が NSTextView でない場合が
    /// あり、guard で自動的にスキップされる。
    /// 非連続レイアウトの可否を、現在の書字方向に合わせて設定する。
    ///
    /// 非連続レイアウトはまだレイアウトしていない領域のサイズを推定値で埋めるため、
    /// レイアウトが進むたびに textView の寸法が変わる (実測で幅 9835 → 13653)。
    /// 縦書きは本文が frame の右端を起点に並ぶので、幅が変わると同じスクロール位置でも
    /// 見えている内容が変わってしまう。保存時のレイアウト修復がレイアウトを確定させる
    /// たびに画面が数行ずれていたのはこれが原因。横書きは推定値の変化が高さに出るが、
    /// 本文は上端起点なので見えている内容は動かない。
    /// したがって縦書きのときだけ非連続レイアウトを切る (2026-08-18)。
    func applyNonContiguousLayoutPolicy() {
        let allows = !isVerticalLayout
        var layoutManagers: [NSLayoutManager] = []
        if let lm = (scrollView1?.documentView as? NSTextView)?.layoutManager { layoutManagers.append(lm) }
        if let lm = (scrollView2?.documentView as? NSTextView)?.layoutManager { layoutManagers.append(lm) }
        for textView in textViews1 + textViews2 {
            if let lm = textView.layoutManager { layoutManagers.append(lm) }
        }
        for layoutManager in layoutManagers where layoutManager.allowsNonContiguousLayout != allows {
            layoutManager.allowsNonContiguousLayout = allows
        }
    }

    func refreshVerticalLayoutIfNeeded() {
        // 少しずつ組んでいる間は、このあと全文を組み終わるので要らない
        guard isVerticalLayout, !isLayingOutLongText else { return }
        let scrollViews = [scrollView1, scrollView2].compactMap { $0 }
        for scrollView in scrollViews where !scrollView.isHidden {
            updateTextViewSize(for: scrollView)
            // 行の長さが変わったときは、少しずつ組み始めている
            if isLayingOutLongText { return }
            guard let textView = scrollView.documentView as? NSTextView,
                  let layoutManager = textView.layoutManager,
                  let textContainer = textView.textContainer else { continue }
            // 全レイアウトを無効化 → ensure で再計算 → textView を再描画
            let fullRange = NSRange(location: 0, length: layoutManager.numberOfGlyphs)
            layoutManager.invalidateLayout(forCharacterRange: fullRange, actualCharacterRange: nil)
            layoutManager.invalidateDisplay(forCharacterRange: fullRange)
            layoutManager.ensureLayout(for: textContainer)
            textView.needsDisplay = true
            scrollView.contentView.needsDisplay = true
            // カーソル位置を anchor にして可視範囲を復元
            let caretRange = NSRange(location: textView.selectedRange().location, length: 0)
            textView.scrollRangeToVisible(caretRange)
        }
    }

    /// 旧名互換のため残置 (Document.save の呼び出しコメントで言及している都合)。
    /// 中身は refreshVerticalLayoutIfNeeded() に統一。
    func refreshTextViewLayoutAfterSave() {
        refreshVerticalLayoutIfNeeded()
    }

    /// 縦書きで「属性追加によって列幅が変わった」直後のレイアウト修復。
    /// ルビ追加/削除のように、文字数は変わらず属性だけが変化するケースで使う。
    ///
    /// 経緯: 軽量版 (updateTextViewSize + needsDisplay のみ) では、属性変更後の
    /// 内部状態が完全に同期しきれず、クリック位置とキャレット表示がズレる事象
    /// が出る (実測で約 8 秒後 = autosave 発火時に refreshVerticalLayoutIfNeeded が
    /// 呼ばれた結果ようやく直る)。したがって、ルビ追加/削除の直後にも保存時と
    /// 同じ重い refresh を同期で呼ぶ。
    ///
    /// 旧版で発生していた稀なレースは `DispatchQueue.main.async` 遅延が原因
    /// だった可能性が高いため、ここでは同期で実行する。
    func refreshVerticalLayoutAfterAttributeChange() {
        refreshVerticalLayoutIfNeeded()
    }

    func updateTextViewSize(for scrollView: NSScrollView) {
        guard let textView = scrollView.documentView as? NSTextView,
              let textContainer = textView.textContainer else { return }

        let containerInset = textView.textContainerInset

        // ルーラーの厚さを考慮してavailableサイズを計算
        // contentView.frameはルーラー表示直後に更新されていない場合があるため、
        // scrollViewのフレームからルーラーの厚さとスクローラーの幅を引いて計算
        var availableWidth = scrollView.contentView.frame.width
        var availableHeight = scrollView.contentView.frame.height

        // ルーラー表示時は、ルーラーの厚さ分を引く
        if isRulerVisible {
            if !isVerticalLayout {
                // 横書き時は水平ルーラーの厚さを引く
                if let horizontalRuler = scrollView.horizontalRulerView {
                    let rulerThickness = horizontalRuler.ruleThickness
                    // contentViewの高さがルーラー分を含んでいる場合は引く
                    if scrollView.contentView.frame.height > scrollView.frame.height - rulerThickness - NSScroller.scrollerWidth(for: .regular, scrollerStyle: scrollView.scrollerStyle) {
                        availableHeight -= rulerThickness
                    }
                }
            } else {
                // 縦書き時は垂直ルーラーの厚さを引く
                if let verticalRuler = scrollView.verticalRulerView {
                    let rulerThickness = verticalRuler.ruleThickness
                    // contentViewの幅がルーラー分を含んでいる場合は引く
                    if scrollView.contentView.frame.width > scrollView.frame.width - rulerThickness - NSScroller.scrollerWidth(for: .regular, scrollerStyle: scrollView.scrollerStyle) {
                        availableWidth -= rulerThickness
                    }
                }
            }
        }

        // 注: 以前「macOS 26 ルーラー補正」として scrollerWidth を追加減算していたが、
        // contentView.frame は既にスクロールバー/ルーラー分が除外済みの実幅を返すため、
        // 二重減算になり行末とウィンドウ枠の間に余分な隙間が出ていた。削除済み。

        // ズーム時の補正: availableWidth/HeightはcontentViewの座標系（表示座標）だが、
        // テキストビューはmagnification前の座標系で動作するため、magnificationで割って変換する。
        // 全ての折り返しモードで適用する（以前 windowWidth は ScalingScrollView に任せる前提で
        // 除外していたが、縦書き windowWidth では ScalingScrollView 側が走らないため、
        // この updateTextViewSize が text 座標に正規化する必要がある）。
        if let scalingScrollView = scrollView as? ScalingScrollView,
           scalingScrollView.magnification != 1.0 {
            let mag = scalingScrollView.magnification
            availableWidth = availableWidth / mag
            availableHeight = availableHeight / mag
        }

        if isVerticalLayout {
            // 縦書きの場合
            let lineHeight: CGFloat
            let padding = textContainer.lineFragmentPadding
            switch lineWrapMode {
            case .paperWidth:
                // 用紙高さ（マージンを除く）を1行の高さとする
                // lineFragmentPadding分を加算して正確な用紙幅位置で折り返す
                // ページ設定のスケール分だけ 1 行に入る文字数が増える（印刷結果と揃える）
                lineHeight = (pageHeight - pageTopMargin - pageBottomMargin) / pagePrintScale + (padding * 2)
            case .windowWidth:
                // ウィンドウ高さを1行の高さとする。
                // containerInset 分だけ引けば、lineFragmentPadding 分は
                // コンテナ内部で処理されるため、ウィンドウ枠ぎりぎりまで行が伸びる。
                lineHeight = availableHeight - (containerInset.height * 2)
            case .noWrap:
                // 折り返さない（十分大きな値を使用）
                lineHeight = 100000
            case .fixedWidth:
                // 固定幅を1行の高さとする（文字数から計算）
                // fixedWidthモードではlineFragmentPaddingを0にして正確な文字数で折り返す
                textContainer.lineFragmentPadding = 0
                // 行の長さは指定文字数ちょうど。containerInset (上下の余白) はコンテナの外側に
                // 付くので、ここで足すと指定より余白ぶん長い行になる。
                lineHeight = getFixedWrapWidthInPoints()
            }

            // 行の長さを入れ直すと、同じ長さでも全文が組み直しになるので、変わったときだけ入れる
            if lineHeight > 0, textContainer.containerSize.width != lineHeight {
                // 長い書類では、ここで止めておいて少しずつ組む (分割やウインドウの大きさの変更でも)
                if laysOutLongVerticalText, let container = textContainer as? EditorTextContainer, container.pause == nil {
                    container.pause = LayoutPause()
                    if !isLayingOutLongText {
                        prepareLongLayout()
                        startLongLayout()
                    }
                }
                textContainer.containerSize = NSSize(width: lineHeight, height: CGFloat.greatestFiniteMagnitude)
            }

            // テキストビューは横に拡張可能（縦書きでは水平方向がスクロール方向）
            textView.isHorizontallyResizable = true
            textView.isVerticallyResizable = lineWrapMode != .windowWidth
            // テキストビューの高さを設定
            // ルーラー表示時のスクロールバー幅補正は availableHeight に既に適用済み
            let textViewHeight = availableHeight
            // maxSizeは幅・高さとも無制限にして、テキストが水平方向に自由に拡張できるようにする
            textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
            textView.minSize = NSSize(width: 0, height: textViewHeight)

            // テキストビューの現在の幅を保持しつつ、高さだけ更新
            // レイアウトを強制的に更新してからフレームサイズを設定
            textView.layoutManager?.ensureLayout(for: textContainer)
            // 縦書きでは「ルビ追加で列幅 (= textView frame の横方向) が増える」
            // ケースを救うため、layoutManager の usedRect に基づく必要幅も
            // max() に加える。これがないと、追加したルビが描画領域に収まらず
            // 右側に空白が残ったまま frame が拡大せず、クリック位置と表示位置が
            // ズレてしまう。縮みは依然として防ぐ (利用者のスクロール位置温存)。
            let used = textView.layoutManager?.usedRect(for: textContainer) ?? .zero
            let neededContentWidth = ceil(used.width + containerInset.width * 2)
            let currentWidth = max(textView.frame.width, availableWidth, neededContentWidth)
            if lineWrapMode == .windowWidth {
                // windowWidthモード: テキストビューの高さをウインドウに合わせる（垂直スクロール不要）
                textView.setFrameSize(NSSize(width: currentWidth, height: textViewHeight))
            } else {
                // paperWidth/fixedWidth/noWrap: コンテンツ高さがウインドウより大きい場合は
                // テキストビューをコンテンツに合わせて拡張し、垂直スクロールを可能にする
                let contentHeight = lineHeight + (containerInset.height * 2)
                textView.setFrameSize(NSSize(width: currentWidth, height: max(textViewHeight, contentHeight)))
            }

            // スクロールバーの設定（両方とも常に表示）
            scrollView.hasHorizontalScroller = true
            scrollView.hasVerticalScroller = true
            scrollView.autohidesScrollers = false

            // 縦書きモードではScalingScrollViewの自動サイズ調整を無効にする
            // （EditorWindowControllerがサイズを管理するため）
            if let scalingScrollView = scrollView as? ScalingScrollView {
                scalingScrollView.autoAdjustsContainerSizeOnFrameChange = false
            }
        } else {
            // 横書きの場合
            let lineWidth: CGFloat
            let padding = textContainer.lineFragmentPadding
            switch lineWrapMode {
            case .paperWidth:
                // 用紙幅（マージンを除く）
                // lineFragmentPadding分を加算して正確な用紙幅位置で折り返す
                // ページ設定のスケール分だけ 1 行に入る文字数が増える（印刷結果と揃える）
                lineWidth = (pageWidth - pageLeftMargin - pageRightMargin) / pagePrintScale + (padding * 2)
            case .windowWidth:
                // ウィンドウ幅に収める。
                // containerInset 分だけ引けば、lineFragmentPadding 分は
                // コンテナ内部で処理されるため、ウィンドウ枠ぎりぎりまで行が伸びる。
                lineWidth = availableWidth - (containerInset.width * 2)
            case .noWrap:
                // 折り返さない（十分大きな値を使用）
                lineWidth = 100000
            case .fixedWidth:
                // 固定幅（文字数から計算）
                // fixedWidthモードではlineFragmentPaddingを0にして正確な文字数で折り返す
                textContainer.lineFragmentPadding = 0
                // containerInset.width分を加算してルーラー上で正確に指定文字数位置で折り返す
                lineWidth = getFixedWrapWidthInPoints() + containerInset.width
            }

            if lineWidth > 0 {
                textContainer.containerSize = NSSize(width: lineWidth, height: CGFloat.greatestFiniteMagnitude)
            }

            // テキストビューのサイズ設定
            // ルーラー表示時のスクロールバー幅補正は availableWidth に既に適用済み
            let textViewWidth: CGFloat
            if lineWrapMode == .windowWidth {
                // windowWidthモードではテキストビューの幅をcontentViewの幅に正確に合わせてスクロールを防ぐ
                textViewWidth = availableWidth
                textView.maxSize = NSSize(width: textViewWidth, height: CGFloat.greatestFiniteMagnitude)
            } else {
                textViewWidth = max(lineWidth + (containerInset.width * 2), availableWidth)
                // 他のモードではmaxSizeを無制限に
                textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
            }
            textView.isHorizontallyResizable = lineWrapMode != .windowWidth
            textView.isVerticallyResizable = true
            textView.setFrameSize(NSSize(width: textViewWidth, height: textView.frame.height))

            // スクロールバーの設定（両方とも常に表示）
            scrollView.hasVerticalScroller = true
            scrollView.hasHorizontalScroller = true
            scrollView.autohidesScrollers = false

            // 横書きモードではwindowWidthの時のみScalingScrollViewの自動サイズ調整を有効にする
            if let scalingScrollView = scrollView as? ScalingScrollView {
                scalingScrollView.autoAdjustsContainerSizeOnFrameChange = (lineWrapMode == .windowWidth)
            }
        }

        textView.needsDisplay = true

        // ウィンドウリサイズや折り返しモード変更で行数が変わる可能性がある
        scheduleStatisticsUpdate()
    }

    // MARK: - NSSplitViewDelegate — see EditorWindowController+SplitView.swift
    // MARK: - Menu Validation

    @objc func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        // 長い書類を組んでいる間は、表示や本文を変える操作を受け付けない
        if isLayingOutLongText { return false }
        if menuItem.action == #selector(toggleToolbarVisibility(_:)) {
            menuItem.title = isToolbarVisible ? "Hide Toolbar".localized : "Show Toolbar".localized
        }
        if menuItem.action == #selector(toggleInspectorBar(_:)) {
            menuItem.title = isInspectorBarVisible ? "Hide Inspector Bar".localized : "Show Inspector Bar".localized
        }
        if menuItem.action == #selector(toggleSidebarPane(_:)),
           let providerID = menuItem.representedObject as? String,
           let provider = sidebarPaneProviders[providerID]
                ?? FeatureProviderRegistry.shared.sidebarPaneProviders.first(where: { $0.identifier == providerID }) {
            let visible = isSidebarPaneVisible(providerIdentifier: providerID)
            let key = visible ? "Hide %@" : "Show %@"
            menuItem.title = String(format: key.localized, provider.displayName)
        }
        if menuItem.action == #selector(toggleDisplayMode(_:)) {
            menuItem.title = displayMode == .continuous ? "Wrap to Page".localized : "Wrap to Window".localized
        }
        if menuItem.action == #selector(toggleSplitView(_:)) {
            menuItem.title = splitMode != .none ? "Collapse Views".localized : "Split View".localized
        }

        // Split mode menu items validation
        if menuItem.action == #selector(setNoSplit(_:)) {
            menuItem.state = splitMode == .none ? .on : .off
        }
        if menuItem.action == #selector(setHorizontalSplit(_:)) {
            menuItem.state = splitMode == .horizontal ? .on : .off
        }
        if menuItem.action == #selector(setVerticalSplit(_:)) {
            menuItem.state = splitMode == .vertical ? .on : .off
        }

        // Line number menu items validation
        if menuItem.action == #selector(hideLineNumbers(_:)) {
            menuItem.state = lineNumberMode == .none ? .on : .off
        }
        if menuItem.action == #selector(showParagraphNumbers(_:)) {
            menuItem.state = lineNumberMode == .paragraph ? .on : .off
        }
        if menuItem.action == #selector(showRowNumbers(_:)) {
            menuItem.state = lineNumberMode == .row ? .on : .off
        }
        if menuItem.action == #selector(toggleLineNumberMode(_:)) {
            menuItem.title = lineNumberMode == .none ? "Show Line Numbers" : "Hide Line Numbers"
        }
        if menuItem.action == #selector(showHideTextRuler(_:)) {
            menuItem.title = isRulerVisible ? "Hide Ruler".localized : "Show Ruler".localized
            menuItem.state = .off
        }

        // Ruler submenu items validation
        if menuItem.action == #selector(setRulerHide(_:)) {
            menuItem.state = rulerType == .none ? .on : .off
        }
        if menuItem.action == #selector(setRulerPoints(_:)) {
            menuItem.state = rulerType == .point ? .on : .off
        }
        if menuItem.action == #selector(setRulerCentimeters(_:)) {
            menuItem.state = rulerType == .centimeter ? .on : .off
        }
        if menuItem.action == #selector(setRulerInches(_:)) {
            menuItem.state = rulerType == .inch ? .on : .off
        }
        if menuItem.action == #selector(setRulerCharacters(_:)) {
            menuItem.state = rulerType == .character ? .on : .off
        }

        // Invisible character menu items validation
        if menuItem.action == #selector(toggleAllInvisibleCharacters(_:)) {
            menuItem.title = invisibleCharacterOptions == .none ? "Show All".localized : "Hide All".localized
        }
        if menuItem.action == #selector(toggleShowReturnCharacter(_:)) {
            menuItem.state = invisibleCharacterOptions.contains(.returnCharacter) ? .on : .off
        }
        if menuItem.action == #selector(toggleShowTabCharacter(_:)) {
            menuItem.state = invisibleCharacterOptions.contains(.tabCharacter) ? .on : .off
        }
        if menuItem.action == #selector(toggleShowSpaceCharacter(_:)) {
            menuItem.state = invisibleCharacterOptions.contains(.spaceCharacter) ? .on : .off
        }
        if menuItem.action == #selector(toggleShowFullWidthSpaceCharacter(_:)) {
            menuItem.state = invisibleCharacterOptions.contains(.fullWidthSpaceCharacter) ? .on : .off
        }
        if menuItem.action == #selector(toggleShowLineSeparator(_:)) {
            menuItem.state = invisibleCharacterOptions.contains(.lineSeparator) ? .on : .off
        }
        if menuItem.action == #selector(toggleShowParagraphSeparator(_:)) {
            menuItem.state = invisibleCharacterOptions.contains(.paragraphSeparator) ? .on : .off
        }
        if menuItem.action == #selector(toggleShowNonBreakingSpace(_:)) {
            menuItem.state = invisibleCharacterOptions.contains(.nonBreakingSpace) ? .on : .off
        }
        if menuItem.action == #selector(toggleShowPageBreak(_:)) {
            menuItem.state = invisibleCharacterOptions.contains(.pageBreak) ? .on : .off
        }
        if menuItem.action == #selector(toggleShowVerticalTab(_:)) {
            menuItem.state = invisibleCharacterOptions.contains(.verticalTab) ? .on : .off
        }

        // Plain/Rich text toggle menu item validation
        if menuItem.action == #selector(toggleRichText(_:)) {
            let isPlainText = textDocument?.documentType == .plain
            menuItem.title = isPlainText ? "Make Rich Text".localized : "Make Plain Text".localized
        }

        // Layout orientation menu item validation
        if menuItem.action == #selector(toggleLayoutOrientation(_:)) {
            menuItem.title = isVerticalLayout ? "Make Horizontal Layout".localized : "Make Vertical Layout".localized
            // Markdown 書類 (リッチ表示中・プレーン編集中いずれも) では縦書きを許可しない。
            // Markdown ソース内の記号・URL は縦書きと相性が悪く、また rich/plain 切替で
            // textStorage を差し替える際に縦書きレイアウトが破綻するため。
            if let document = textDocument,
               document.isMarkdownDocument
                || document.isMarkdownFileOrType {
                return false
            }
        }

        // Line wrap mode menu items validation
        // ページ表示モードでは実際の動作は常に「用紙幅に合わせる」固定なので、
        // 他の折り返しモードは選択不可にする（見かけ上選択できても動作しないのを防ぐ）。
        if menuItem.action == #selector(setLineWrapPaperWidth(_:)) {
            if displayMode == .page {
                menuItem.state = .on
            } else {
                menuItem.state = lineWrapMode == .paperWidth ? .on : .off
            }
        }
        if menuItem.action == #selector(setLineWrapWindowWidth(_:)) {
            if displayMode == .page {
                menuItem.state = .off
                return false
            }
            menuItem.state = lineWrapMode == .windowWidth ? .on : .off
        }
        if menuItem.action == #selector(setLineWrapNoWrap(_:)) {
            if displayMode == .page {
                menuItem.state = .off
                return false
            }
            menuItem.state = lineWrapMode == .noWrap ? .on : .off
        }
        if menuItem.action == #selector(setLineWrapFixedWidth(_:)) {
            // メニュータイトルに現在の文字数を表示
            menuItem.title = String(format: "Fixed Width (%dchars.)...".localized, fixedWrapWidthInChars)
            if displayMode == .page {
                menuItem.state = .off
                return false
            }
            menuItem.state = lineWrapMode == .fixedWidth ? .on : .off
        }

        // Auto Indent menu item validation
        if menuItem.action == #selector(toggleAutoIndent(_:)) {
            if let presetData = textDocument?.presetData {
                menuItem.state = presetData.format.autoIndent ? .on : .off
            } else {
                menuItem.state = .off
            }
        }

        // Word Wrapping menu items validation
        if menuItem.action == #selector(setWordWrappingSystemDefault(_:)) {
            if let presetData = textDocument?.presetData {
                menuItem.state = presetData.format.wordWrappingType == .systemDefault ? .on : .off
            } else {
                menuItem.state = .off
            }
        }
        if menuItem.action == #selector(setWordWrappingJapanese(_:)) {
            if let presetData = textDocument?.presetData {
                menuItem.state = presetData.format.wordWrappingType == .japaneseWordwrap ? .on : .off
            } else {
                menuItem.state = .off
            }
        }
        if menuItem.action == #selector(setWordWrappingNone(_:)) {
            if let presetData = textDocument?.presetData {
                menuItem.state = presetData.format.wordWrappingType == .dontWordwrap ? .on : .off
            } else {
                menuItem.state = .off
            }
        }

        // Prevent Editing menu item validation
        if menuItem.action == #selector(togglePreventEditing(_:)) {
            let isEditable = currentTextView()?.isEditable ?? true
            menuItem.title = isEditable ? "Prevent Editing".localized : "Allow Editing".localized
        }

        // Wrapped Line Indent menu item validation (Plain Text only)
        if menuItem.action == #selector(showWrappedLineIndentPanel(_:)) {
            // プレーンテキストの時だけ有効
            let isPlainText = textDocument?.documentType == .plain
            // 折り返し行のインデントがオンならチェックを付ける
            let isOn = isPlainText && (textDocument?.presetData?.format.indentWrappedLines ?? false)
            menuItem.state = isOn ? .on : .off
            return isPlainText
        }

        return true
    }

    // MARK: - NSWindowDelegate

    func windowWillClose(_ notification: Notification) {
        // クラッシュ回避のテアダウン (makeFirstResponder(nil) / page mode の
        // textView 切り離し) は、未保存書類 (fileURL == nil) や presetData なしの
        // 書類でも必ず実行する必要がある。プリセット保存処理の guard に巻き込まれて
        // スキップされないよう、defer で確実に走らせる。
        defer { teardownTextViewsBeforeClose() }

        // 長い書類を組んでいる途中なら、やめて閉じる。スクロール位置はまだ決まっていないので記録しない
        let closesWhileLayingOut = isLayingOutLongText
        let changesOrientation = longLayout?.isChangingOrientation == true
        cancelLongLayout()

        // ウィンドウが閉じる前にプリセットデータを保存
        guard let document = textDocument,
              let url = document.fileURL,
              document.presetData != nil else { return }

        // 現在のウィンドウフレームを取得してプリセットデータに反映
        if let window = self.window {
            let frame = window.frame
            document.presetData?.view.windowX = frame.origin.x
            document.presetData?.view.windowY = frame.origin.y
            document.presetData?.view.windowWidth = frame.size.width
            document.presetData?.view.windowHeight = frame.size.height
        }

        // 選択範囲を保存
        // Continuousモードの場合
        if displayMode == .continuous,
           let textView = scrollView1?.documentView as? NSTextView {
            let selectedRange = textView.selectedRange()
            document.presetData?.view.selectedRangeLocation = selectedRange.location
            document.presetData?.view.selectedRangeLength = selectedRange.length
        }
        // Pageモードの場合（textViews1配列の最初のテキストビューから選択範囲を取得）
        else if displayMode == .page,
                let textView = textViews1.first {
            let selectedRange = textView.selectedRange()
            document.presetData?.view.selectedRangeLocation = selectedRange.location
            document.presetData?.view.selectedRangeLength = selectedRange.length
        }

        // スクロール位置を保存（ページモードのピクセル位置復元用）。
        // 連続モードはピクセル位置ではなくカーソル位置（selectedRange）で復元するため、
        // ここで保存する scrollPositionX/Y は連続モードでは使用されない。
        // かつては連続モードの保存側でも glyphRange(for:) を呼んで復元側と座標系を合わせて
        // いたが、大きなファイルで閉じる際に数秒ハングする副作用があり、カーソル位置復元へ
        // 統一したことで不要になったため削除した。
        if closesWhileLayingOut {
            // 開いている途中なら前回の位置をそのまま残す。縦横を切り替えている途中なら前の向きの位置なので消し、
            // 次は選択範囲を見せる。
            if changesOrientation {
                document.presetData?.view.scrollPositionX = nil
                document.presetData?.view.scrollPositionY = nil
            }
        } else if let scrollView = scrollView1 {
            let scrollPosition = scrollView.contentView.bounds.origin
            document.presetData?.view.scrollPositionX = scrollPosition.x
            document.presetData?.view.scrollPositionY = scrollPosition.y
        }

        // ツールバー設定を保存
        saveToolbarConfiguration()

        // self.printInfo を presetData に同期する。
        // 読み込み時に applyLoadedDocumentAttributeViewSettings が RTF Document
        // Attributes の paperSize で presetData.printInfo.paperWidth/Height を
        // 上書きするが orientation は更新しないため、xattr の orientation と
        // paperSize が不整合になることがある。保存せずに閉じた場合、その不整合な
        // presetData がそのまま xattr に書き戻されて再オープン時に landscape が
        // portrait に戻る問題を防ぐため、ここで self.printInfo（ユーザーが
        // 実際に見ている値）から presetData を同期する。
        document.presetData?.printInfo = NewDocData.PrintInfoData(from: document.printInfo)
        document.presetData?.pageLayout.topMarginPoints = document.printInfo.topMargin
        document.presetData?.pageLayout.leftMarginPoints = document.printInfo.leftMargin
        document.presetData?.pageLayout.rightMarginPoints = document.printInfo.rightMargin
        document.presetData?.pageLayout.bottomMarginPoints = document.printInfo.bottomMargin
        document.presetData?.pageLayout.printScale = document.printInfo.scalingFactor

        // 診断: 閉じる時に保存する位置を記録 (「前回と違う位置で開く」問題の調査用)
        Logger(subsystem: "jp.co.artman21.Jedit", category: "position")
            .error("saveOnClose doc=\(url.lastPathComponent, privacy: .public) selLoc=\(document.presetData?.view.selectedRangeLocation ?? -1) selLen=\(document.presetData?.view.selectedRangeLength ?? -1) scrollY=\(document.presetData?.view.scrollPositionY ?? -1) displayMode=\(String(describing: self.displayMode), privacy: .public)")

        // プリセットデータを拡張属性に保存（修正日付を保持）
        document.savePresetDataToExtendedAttribute(at: url)
    }

    /// ウィンドウクローズ直前の textView テアダウン。
    /// page mode の textViews1[i] / textViews2[i] が window 経由のテアダウンで
    /// 共有 layoutManager との解放順序が崩れて NSTextView dealloc 内で
    /// クラッシュする現象 (特にカーソルがページ 2 以降にある場合) を回避するため、
    /// 明示的に first responder を辞退させ、page mode では各 textView を
    /// superview から外して layoutManager との結合を弱める。
    /// 書類の保存状態に関わらず常に実行する必要がある。
    private func teardownTextViewsBeforeClose() {
        if let win = self.window, win.firstResponder is NSTextView {
            win.makeFirstResponder(nil)
        }
        if displayMode == .page {
            detachPageModeTextViewsForTeardown()
        }
    }

    /// page mode のテアダウン直前に、textViews1 / textViews2 を superview と
    /// layoutManager から切り離して、window 経由の自動 release 連鎖でクラッシュ
    /// しないようにする防御的クリーンアップ。
    private func detachPageModeTextViewsForTeardown() {
        let allPageTextViews = textViews1 + textViews2
        for tv in allPageTextViews {
            // textContainer を layoutManager から外す。これで layoutManager は
            // この textView/textContainer を参照しなくなる。
            if let lm = tv.layoutManager,
               let tc = tv.textContainer,
               let idx = lm.textContainers.firstIndex(of: tc) {
                lm.removeTextContainer(at: idx)
            }
            // view 階層からも外す。
            tv.removeFromSuperview()
        }
        textViews1.removeAll()
        textViews2.removeAll()
        textContainers1.removeAll()
        textContainers2.removeAll()
    }

    func windowDidResize(_ notification: Notification) {
        // ウィンドウモードの場合のみテキストビューのサイズを更新
        // （ページモードは固定サイズのページなので更新不要）
        guard displayMode == .continuous else { return }
        guard let window = self.window, !window.inLiveResize else { return }

        if let scrollView = scrollView1 {
            updateTextViewSize(for: scrollView)
        }
        if let scrollView = scrollView2, !scrollView.isHidden {
            updateTextViewSize(for: scrollView)
        }
    }

    func windowDidEndLiveResize(_ notification: Notification) {
        // ウィンドウモードの場合、ライブリサイズ終了時にレイアウトを更新
        guard displayMode == .continuous else { return }

        if let scrollView = scrollView1 {
            updateTextViewSize(for: scrollView)
        }
        if let scrollView = scrollView2, !scrollView.isHidden {
            updateTextViewSize(for: scrollView)
        }
    }

    // MARK: - NSLayoutManagerDelegate

    // ページ操作中の再入防止フラグ（より広範囲に適用）
    var isUpdatingPages: Bool = false
    var isAddingPage: Bool = false
    // レイアウト方向切り替え中フラグ（ページ追加を抑制）
    var isChangingLayoutOrientation: Bool = false
    // 長い書類を少しずつ組んでいる途中の状態 (EditorWindowController+LongLayout.swift)
    var longLayout: LongLayout?
    // それが終わったら行うこと
    var longLayoutCompletions: [() -> Void] = []
    // 縦書き・横書きの切り替えのために setupTextViews を呼んでいる間 true (進み具合の文言に使う)
    var isRebuildingForOrientation = false
    // 遅延削除中フラグ
    private var isDelayedRemoveScheduled: Bool = false
    // 以下 4 つはペイン (layoutManager) ごとに持つ。スプリット時は 2 つの layoutManager が
    // 同じ本文を並行してレイアウトするので、共有すると片方の進み具合がもう片方の
    // 判定に混ざる。実際、1 つ目のペインが記録した「レイアウト済み位置」と 2 つ目の
    // ペインの位置が (同じ本文・同じ推定ページ数なので) 一致し、2 つ目が「進捗なし」と
    // 誤判定されてページ追加が止まり、推定ページ数より後ろのページが作られなかった。
    //
    // レイアウトチェックのワークアイテム（デバウンス用）
    var layoutCheckWorkItem: [ScrollViewTarget: DispatchWorkItem] = [:]
    // 遅延チェックで最後にページを足したときの、入りきった文字数と書類の長さ（1 ページに入らないものがあるとき、
    // 足し続けないように）
    var lastOverflow: [ScrollViewTarget: (laidOut: Int, length: Int)] = [:]
    // レイアウト完了後のクールダウン期間終了時刻
    var layoutCooldownUntil: [ScrollViewTarget: Date] = [:]
    // 前回 addPage 時点でレイアウト済みだった文字位置
    // （進捗せずに addPage が繰り返されるのを検出して無限ループを防ぐ安全網）
    var lastAddPageLayoutedChar: [ScrollViewTarget: Int] = [:]
    // addPage が非同期スケジュール済みかどうか（多重登録防止）
    var isAddPageScheduled: Set<ScrollViewTarget> = []

    // 各 container の前回 layoutFinished 時の charRange キャッシュ
    // (キーは container を保持する layoutManager のオブジェクト ID)
    // 編集後にレイアウトが再フローして glyph がコンテナ間を移動したとき、
    // 影響を受けた container の textView を再描画させるための差分検出用。
    private var lastContainerCharRanges: [ObjectIdentifier: (ranges: [NSRange], textLength: Int)] = [:]

    func layoutManager(_ layoutManager: NSLayoutManager, didCompleteLayoutFor textContainer: NSTextContainer?, atEnd layoutFinishedFlag: Bool) {
        // デバッグ出力（必要時のみ有効化）
        // print("didCompleteLayoutFor: layoutFinishedFlag=\(layoutFinishedFlag), isUpdatingPages=\(isUpdatingPages)")

        // レイアウト方向切り替え中はスキップ
        guard !isChangingLayoutOrientation else { return }
        // 長い書類を少しずつ組んでいる間は、ページの追加も含めて layOutPages が行う
        guard !isLayingOutLongText else { return }

        // どのscrollViewに対応するlayoutManagerかを判定
        var target: ScrollViewTarget?
        var targetScrollView: NSScrollView?

        if layoutManager === layoutManager1 {
            target = .scrollView1
            targetScrollView = scrollView1
        } else if layoutManager === layoutManager2 {
            target = .scrollView2
            targetScrollView = scrollView2
        }

        guard let target = target,
              let scrollView = targetScrollView else {
            return
        }

        // textContainerがnilでない場合のみ処理
        if let textContainer = textContainer {
            // レイアウトマネージャのコンテナを直接使用（キャッシュ配列との同期ずれを防ぐ）
            let lmContainers = layoutManager.textContainers
            let isLastContainerInLM = lmContainers.last === textContainer

            // 最後のコンテナでレイアウトが完了していない場合、新しいページを追加
            if isLastContainerInLM && !layoutFinishedFlag {
                // クールダウン期間中はページ追加をスキップ。入りきらない文字が残っていれば、あとの遅延チェックで足す
                if let cooldownUntil = layoutCooldownUntil[target], Date() < cooldownUntil {
                    scheduleLayoutCheck(layoutManager: layoutManager, scrollView: scrollView, target: target)
                    return
                }

                // まだレイアウトされていない文字があるかチェック
                if let textStorage = layoutManager.textStorage {
                    let totalCharacters = textStorage.length
                    if totalCharacters > 0 {
                        // 全コンテナでレイアウトされた最後の文字位置を取得
                        var lastLayoutedChar = 0
                        for charRange in layoutManager.characterRanges(of: lmContainers) where charRange.length > 0 {
                            lastLayoutedChar = max(lastLayoutedChar, NSMaxRange(charRange))
                        }

                        // すべてのテキストがレイアウト済みならクールダウンを設定
                        if lastLayoutedChar >= totalCharacters {
                            layoutCooldownUntil[target] = Date().addingTimeInterval(0.5)
                            lastAddPageLayoutedChar[target] = nil
                            return
                        }

                        // 前回 addPage 時から進捗しているかを確認（無限ループ防止の安全網）
                        if (lastAddPageLayoutedChar[target] ?? -1) >= lastLayoutedChar {
                            layoutCooldownUntil[target] = Date().addingTimeInterval(0.5)
                            lastAddPageLayoutedChar[target] = nil
                            return
                        }
                        lastAddPageLayoutedChar[target] = lastLayoutedChar

                        // addPage をデリゲート内で同期的に呼ぶと、addPage 中のプロパティ設定
                        // （isSelectable 等）が setNeedsDisplayInRect 経由で fill-holes を
                        // 再帰的に走らせ、NSLayoutManager の外側ループが進捗ゼロで
                        // 回り続けてフリーズする。次のランループに defer することで断ち切る。
                        if !isAddPageScheduled.contains(target) {
                            isAddPageScheduled.insert(target)
                            DispatchQueue.main.async { [weak self] in
                                guard let self = self else { return }
                                self.isAddPageScheduled.remove(target)
                                let count = self.pagesNeeded(after: lastLayoutedChar, textLength: totalCharacters, pageCount: lmContainers.count)
                                self.addPages(count: count, to: layoutManager, in: scrollView, for: target)
                            }
                        }
                    }
                }
                return
            } else if !layoutFinishedFlag {
                // 最後のコンテナではないが、レイアウトが完了していない（デバッグ用）
                // print("didCompleteLayoutFor: containerIndex=\(containerIndexInLM)/\(lmContainers.count-1)")
            }
        }

        // レイアウトが完了した場合、ページ数を確定し、フレームを更新
        if layoutFinishedFlag {
            // レイアウト完了時は進捗トラッカーをリセット
            lastAddPageLayoutedChar[target] = nil
            // 再入防止（ここに到達した場合は isUpdatingPages は false）
            isUpdatingPages = true
            defer {
                isUpdatingPages = false
                // 処理完了後、遅延チェックをスケジュール（デバウンス：毎回リセット）
                scheduleLayoutCheck(layoutManager: layoutManager, scrollView: scrollView, target: target)
            }

            // すべてのテキストがレイアウト済みか確認
            let textLength = layoutManager.textStorage?.length ?? 0
            var totalLayoutedChars = 0
            let allContainers = layoutManager.textContainers
            let charRanges = Dictionary(uniqueKeysWithValues: zip(allContainers.map(ObjectIdentifier.init),
                                                                  layoutManager.characterRanges(of: allContainers)))
            for charRange in charRanges.values where charRange.length > 0 {
                totalLayoutedChars = max(totalLayoutedChars, NSMaxRange(charRange))
            }
            // すべてレイアウト済みならクールダウンを設定
            if totalLayoutedChars >= textLength {
                layoutCooldownUntil[target] = Date().addingTimeInterval(0.5)
            }

            // ページ数を確定
            let currentContainers = target == .scrollView1 ? textContainers1 : textContainers2
            let finalPageCount = currentContainers.count
            if let pagesView = (target == .scrollView1 ? pagesView1 : pagesView2) {
                pagesView.setNumberOfPages(finalPageCount)
            }

            // 各 container の現在の charRange を計算し、前回キャッシュと比較。
            // glyph がコンテナ間を移動した container (= charRange が変動した container)
            // の textView を再描画させる。NSLayoutManager は glyph をコンテナ間で
            // 再配分しても、各 textView の display invalidation までは面倒見ないため、
            // 例えば見出し段落の paragraph keep-together で line が前ページから次ページに
            // 押し出されたとき、前ページ側に旧描画が残る (ゴースト) 問題が発生する。
            // それを防ぐためここで差分検出して needsDisplay を立てる。
            let lmKey = ObjectIdentifier(layoutManager)
            let (prevRanges, prevLength) = lastContainerCharRanges[lmKey] ?? ([], 0)
            var newRanges: [NSRange] = []
            let currentTextViews = target == .scrollView1 ? textViews1 : textViews2
            // キャッシュ配列に layoutManager 未所属のコンテナが紛れていると
            // glyphRange(for:) が例外を投げるため、実在するものだけを対象にする
            for (i, container) in currentContainers.enumerated() {
                guard let charRange = charRanges[ObjectIdentifier(container)] else {
                    newRanges.append(NSRange(location: NSNotFound, length: 0))
                    continue
                }
                newRanges.append(charRange)

                // 前回と異なる範囲を持つ container は再描画。編集した所より後ろのページは、入っている文字が
                // 同じでも位置が増減した文字数だけずれるので、書類の終わりから数えた位置が同じなら変わって
                // いないとみなす (何百ページもの描き直しを頼むと、1 文字の入力のたびに画面が止まる)。
                let prev = i < prevRanges.count ? prevRanges[i] : NSRange(location: NSNotFound, length: 0)
                let isSame = prev.length == charRange.length && prev.location != NSNotFound
                    && (prev.location == charRange.location
                        || prevLength - prev.location == textLength - charRange.location)
                if !isSame, i < currentTextViews.count {
                    currentTextViews[i].needsDisplay = true
                }
            }
            lastContainerCharRanges[lmKey] = (newRanges, textLength)

            // 行番号は MultiplePageView が glyph レイアウトに基づいてページ余白に描画する。
            // フォントの大きく/小さく等で行送りが変わると、ページ数が同じでも各行の
            // 位置がずれるため行番号と本文がずれる。setNumberOfPages はページ数が
            // 変化しないと needsDisplay を立てないので、行番号表示中はレイアウト完了の
            // たびに明示的に再描画してずれを解消する（横書き・縦書き共通）。
            if lineNumberMode != .none,
               let pagesView = (target == .scrollView1 ? pagesView1 : pagesView2) {
                pagesView.needsDisplay = true
            }

            // 全テキストビューのフレームとレイアウト方向の更新はレイアウトパス外で行う。
            // setLayoutOrientation はコンテナのレイアウトを無効化するため、
            // デリゲート内で同期的に呼ぶと fill-holes の再入ループを誘発する。
            DispatchQueue.main.async { [weak self] in
                self?.updateAllTextViewFrames(for: target)
            }

            // 余分なページの削除は遅延チェック（checkForLayoutIssues）でのみ行う
            // レイアウト中にremoveExcessPagesを呼ぶと同期ずれが発生する

            // ペンディング中のスクロール位置を適用（全ページ確定後のみ）
            // ページモードは動的にページを追加していくため、レイアウト完了のたびに適用すると
            // まだ全ページが構築されておらず documentView が本来より短い。その状態で末尾付近の
            // スクロール位置を適用すると中程にクランプされ、その後 applyPendingScrollPosition が
            // pendingScrollPosition を nil にクリアするため、以降のページ追加で再適用されず
            // 中程で止まってしまう。全テキストがレイアウトされ最終ページ数・高さが確定した
            // （totalLayoutedChars >= textLength）タイミングでのみ適用する。
            if pendingScrollPosition != nil && target == .scrollView1 && totalLayoutedChars >= textLength {
                DispatchQueue.main.async { [weak self] in
                    self?.applyPendingScrollPosition()
                }
            }
        }
    }

    /// 遅延チェックを予約し直す（デバウンス）。
    func scheduleLayoutCheck(layoutManager: NSLayoutManager, scrollView: NSScrollView, target: ScrollViewTarget,
                             previousLaidOut: Int? = nil) {
        layoutCheckWorkItem[target]?.cancel()
        let workItem = DispatchWorkItem { [weak self] in
            self?.layoutCheckWorkItem[target] = nil
            self?.layoutCooldownUntil[target] = nil  // クールダウンをクリア
            self?.checkForLayoutIssues(layoutManager: layoutManager, scrollView: scrollView, target: target,
                                       previousLaidOut: previousLaidOut)
        }
        layoutCheckWorkItem[target] = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: workItem)
    }

    /// 入りきらない文字のために足すページ数の見積もり。
    /// 文字を大きくしたときなどは何百ページも足りなくなり、1 ページ足すたびに全ページの枠を決め直すと何分も
    /// かかるので、まとめて足す (余りはあとで取り除く)。
    func pagesNeeded(after laidOut: Int, textLength: Int, pageCount: Int) -> Int {
        let charsPerPage = max(1, laidOut / max(1, pageCount))
        return max(1, min(500, (textLength - laidOut) / charsPerPage))
    }

    /// 全テキストビューのフレームとレイアウト方向を更新
    /// ページ表示モードでページ設定のスケールをテキストビューに反映する。
    ///
    /// frame は用紙上の物理サイズ (documentRect) のまま、bounds を 1/scale の
    /// 論理サイズにすることで、テキストコンテナ (documentSizeInPage も 1/scale)
    /// の内容が scale 倍で描画される。印刷時の PrintPageView と同じ見え方になる。
    func applyPrintScale(to textView: NSTextView, pagesView: MultiplePageView) {
        let scale = pagesView.printScale
        let frameSize = textView.frame.size
        guard scale.isFinite, scale > 0,
              frameSize.width > 0, frameSize.height > 0 else { return }
        let logicalSize = NSSize(width: frameSize.width / scale,
                                 height: frameSize.height / scale)
        // 縦書きのテキストビューは bounds が 90 度回っていて、幅と高さが入れ替わる。そのまま比べると
        // いつも違うとみなし、全ページに毎回設定し直してしまう。
        let current = textView.layoutOrientation == .vertical
            ? NSSize(width: textView.bounds.height, height: textView.bounds.width) : textView.bounds.size
        if abs(current.width - logicalSize.width) > 0.01
            || abs(current.height - logicalSize.height) > 0.01 {
            textView.setBoundsSize(logicalSize)
        }
    }

    func updateAllTextViewFrames(for target: ScrollViewTarget) {
        let textViews: [NSTextView]
        let pagesView: MultiplePageView?

        switch target {
        case .scrollView1:
            textViews = textViews1
            pagesView = pagesView1
        case .scrollView2:
            textViews = textViews2
            pagesView = pagesView2
        }

        guard let pagesView = pagesView else { return }

        let orientation: NSLayoutManager.TextLayoutOrientation = isVerticalLayout ? .vertical : .horizontal

        for (index, tv) in textViews.enumerated() {
            // 同じ枠でも設定し直すと、ページごとにルーラーの更新や描き直しが起き、何百ページもある書類では
            // 1 文字の入力のたびに画面が止まる。変わったページだけ設定する。
            let frame = pagesView.documentRect(forPageNumber: index)
            if tv.frame.size != frame.size {
                tv.frame = frame
            } else if tv.frame.origin != frame.origin {
                tv.setFrameOrigin(frame.origin)
            }
            // レイアウト方向が異なる場合のみ設定（不要な再レイアウトを避ける）
            if tv.layoutOrientation != orientation {
                tv.setLayoutOrientation(orientation)
            }
            // frame 更新で bounds も追随するため、スケールを再適用する
            applyPrintScale(to: tv, pagesView: pagesView)
            // 非表示だったテキストビューを表示
            if tv.isHidden {
                tv.isHidden = false
            }
        }
    }

    // MARK: - Text Editing Preferences through Print Configuration — see EditorWindowController+TextPrefs.swift

    // Lazy panel properties kept in class body (required for stored property semantics)
    lazy var tabWidthPanel = TabWidthPanel()
    lazy var lineSpacingPanel = LineSpacingPanel()
    lazy var wrappedLineIndentPanel = WrappedLineIndentPanel()
    lazy var documentColorsPanel: DocumentColorsPanel? = DocumentColorsPanel.loadFromNib()
    lazy var pageLayoutPanel: PageLayoutPanel? = PageLayoutPanel.loadFromNib()

    // MARK: - Toolbar Encoding Item — see EditorWindowController+Toolbar.swift
    // MARK: - NSToolbarDelegate — see EditorWindowController+Toolbar.swift

    // MARK: - Document Statistics Calculation — see EditorWindowController+Statistics.swift
    // MARK: - Statistics Counting Helpers — see EditorWindowController+Statistics.swift

    /// 統計計算をスケジュールするための DispatchWorkItem（coalescing 用）
    var statisticsWorkItem: DispatchWorkItem?
    /// 文字数・単語数を数える処理 (バックグラウンド)。まだ始まっていなければ取り消せる。
    var statisticsCountItem: DispatchWorkItem?
    /// ページ表示の組み直しの途中で行数を数えたか。
    var isStatisticsLayoutIncomplete = false
    let statisticsQueue = DispatchQueue(label: "jp.co.artman21.Jedit.statistics", qos: .userInitiated)
    /// スプリット時にペイン間で選択範囲を揃える処理の予約 (デバウンス用)
    var selectionSyncWorkItem: DispatchWorkItem?
    /// 選択範囲を相手ペインへ写している最中 (相手ペインからの通知で再予約しないため)
    var isSyncingSelectionAcrossPanes = false

    // MARK: - Find Bar — see EditorWindowController+FindBar.swift
}

// MARK: - FindBarDelegate — see EditorWindowController+FindBar.swift
