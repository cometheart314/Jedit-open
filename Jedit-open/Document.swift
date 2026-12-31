//
//  Document.swift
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
import UniformTypeIdentifiers
import os.log
import os

// MARK: - LineEnding

/// 改行コードの種類
enum LineEnding: Int, CaseIterable {
    case lf = 0      // Unix (LF: \n)
    case cr = 1      // Classic Mac (CR: \r)
    case crlf = 2    // Windows (CRLF: \r\n)

    var description: String {
        switch self {
        case .lf: return "LF (Unix)"
        case .cr: return "CR (Classic Mac)"
        case .crlf: return "CRLF (Windows)"
        }
    }

    var shortDescription: String {
        switch self {
        case .lf: return "LF"
        case .cr: return "CR"
        case .crlf: return "CRLF"
        }
    }

    /// 改行文字列
    var string: String {
        switch self {
        case .lf: return "\n"
        case .cr: return "\r"
        case .crlf: return "\r\n"
        }
    }

    /// 文字列から改行コードを検出（任意のスレッドから呼び出し可能）
    static nonisolated func detect(in string: String) -> LineEnding {
        var lfCount = 0
        var crCount = 0
        var crlfCount = 0

        // UTF-16 のコード単位で数える。Character (書記素) 単位だと "\r\n" が
        // 1 文字にまとまり "\r" にも "\n" にも一致しないため CRLF を検出できない。
        // 書記素への分解自体も大きなファイルでは遅い (4.7MB で 0.5 秒超)。
        let cr: UInt16 = 0x0D
        let lf: UInt16 = 0x0A
        var previousWasCR = false
        for unit in string.utf16 {
            if unit == lf {
                if previousWasCR {
                    crCount -= 1
                    crlfCount += 1
                } else {
                    lfCount += 1
                }
            } else if unit == cr {
                crCount += 1
            }
            previousWasCR = unit == cr
        }

        // 最も多い改行コードを返す（デフォルトはLF）
        if crlfCount >= lfCount && crlfCount >= crCount && crlfCount > 0 {
            return .crlf
        } else if crCount >= lfCount && crCount > 0 {
            return .cr
        } else {
            return .lf
        }
    }
}

// MARK: - AttachmentBoundsInfo

/// 画像attachmentのbounds情報を保存するための構造体
struct AttachmentBoundsInfo: Codable {
    let location: Int
    let filename: String
    let width: CGFloat
    let height: CGFloat
    /// 文書内の全添付における出現順インデックス（0 始まり）。
    /// ファイル名はシリアライズで採番し直されるため照合の identity として不安定。
    /// 出現順はラウンドトリップ／保存・読込で保たれる不変量なので、これを主キーに
    /// して取り違え（A 画像のサイズが B 画像へ適用される縦横比破壊）を根治する。
    /// 旧フォーマット（このフィールド無し）は nil となり、filename/location 照合へ
    /// フォールバックする。
    var order: Int? = nil
}

class Document: NSDocument {

    // MARK: - Notifications

    static let documentTypeDidChangeNotification = Notification.Name("DocumentTypeDidChange")
    static let printInfoDidChangeNotification = Notification.Name("PrintInfoDidChange")
    static let statisticsDidChangeNotification = Notification.Name("DocumentStatisticsDidChange")

    // MARK: - Extended Attribute Keys

    /// プリセットデータを保存する拡張属性キー
    static let presetDataExtendedAttributeKey = "jp.co.artman21.jedit.presetData"

    // MARK: - Selection Proxy for AppleScript

    /// AppleScript の `set font/size/color of selection` で元の textStorage に属性変更を反映するプロキシ
    /// NSTextStorage のサブクラスとして、読み取りは選択範囲のコピーを返し、
    /// 属性の書き込みは元の textStorage の対応範囲に直接適用する
    private class SelectionProxyTextStorage: NSTextStorage {
        private let backingStorage: NSTextStorage
        private let backingRange: NSRange
        private let localStorage: NSMutableAttributedString
        private weak var textView: NSTextView?

        init(backingStorage: NSTextStorage, range: NSRange, textView: NSTextView?) {
            self.backingStorage = backingStorage
            self.backingRange = range
            self.textView = textView
            self.localStorage = NSMutableAttributedString(
                attributedString: backingStorage.attributedSubstring(from: range)
            )
            super.init()
        }

        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }

        required init?(pasteboardPropertyList propertyList: Any, ofType type: NSPasteboard.PasteboardType) {
            fatalError("init(pasteboardPropertyList:ofType:) has not been implemented")
        }

        override var string: String {
            return localStorage.string
        }

        override func attributes(at location: Int, effectiveRange range: NSRangePointer?) -> [NSAttributedString.Key: Any] {
            return localStorage.attributes(at: location, effectiveRange: range)
        }

        override func replaceCharacters(in range: NSRange, with str: String) {
            localStorage.replaceCharacters(in: range, with: str)
            edited(.editedCharacters, range: range, changeInLength: str.count - range.length)
        }

        override func setAttributes(_ attrs: [NSAttributedString.Key: Any]?, range: NSRange) {
            localStorage.setAttributes(attrs, range: range)
            edited(.editedAttributes, range: range, changeInLength: 0)
            // 元の textStorage にも属性を適用（Undo 対応）
            applyToBackingStorage(range: range) { mappedRange in
                backingStorage.setAttributes(attrs, range: mappedRange)
            }
        }

        override func addAttributes(_ attrs: [NSAttributedString.Key: Any], range: NSRange) {
            localStorage.addAttributes(attrs, range: range)
            edited(.editedAttributes, range: range, changeInLength: 0)
            // 元の textStorage にも属性を適用（Undo 対応）
            applyToBackingStorage(range: range) { mappedRange in
                backingStorage.addAttributes(attrs, range: mappedRange)
            }
        }

        /// backingStorage への変更を Undo 対応で適用するヘルパー
        private func applyToBackingStorage(range: NSRange, apply: (NSRange) -> Void) {
            let mappedRange = NSRange(
                location: backingRange.location + range.location,
                length: range.length
            )
            guard mappedRange.location + mappedRange.length <= backingStorage.length else { return }
            // shouldChangeText で Undo マネージャに変更を登録
            if let tv = textView {
                tv.shouldChangeText(in: mappedRange, replacementString: nil)
            }
            backingStorage.beginEditing()
            apply(mappedRange)
            backingStorage.endEditing()
            if let tv = textView {
                tv.didChangeText()
            }
        }

        // MARK: - KVC for AppleScript (font, size, color)

        @objc var fontName: String {
            get {
                guard localStorage.length > 0 else { return "" }
                let font = localStorage.attribute(.font, at: 0, effectiveRange: nil) as? NSFont
                return font?.fontName ?? ""
            }
            set {
                let range = NSRange(location: 0, length: localStorage.length)
                guard range.length > 0 else { return }
                // 各文字のフォントサイズを保持しつつフォント名だけ変更
                localStorage.enumerateAttribute(.font, in: range) { value, attrRange, _ in
                    let currentFont = value as? NSFont ?? NSFont.systemFont(ofSize: 12)
                    if let newFont = NSFont(name: newValue, size: currentFont.pointSize) {
                        localStorage.addAttribute(.font, value: newFont, range: attrRange)
                        applyToBackingStorage(range: attrRange) { mappedRange in
                            backingStorage.addAttribute(.font, value: newFont, range: mappedRange)
                        }
                    }
                }
            }
        }

        @objc var fontSize: Int {
            get {
                guard localStorage.length > 0 else { return 12 }
                let font = localStorage.attribute(.font, at: 0, effectiveRange: nil) as? NSFont
                return Int(font?.pointSize ?? 12)
            }
            set {
                let range = NSRange(location: 0, length: localStorage.length)
                guard range.length > 0 else { return }
                let newSize = CGFloat(newValue)
                // 各文字のフォント名を保持しつつサイズだけ変更
                localStorage.enumerateAttribute(.font, in: range) { value, attrRange, _ in
                    let currentFont = value as? NSFont ?? NSFont.systemFont(ofSize: 12)
                    let newFont = NSFont(name: currentFont.fontName, size: newSize)
                                  ?? NSFont.systemFont(ofSize: newSize)
                    localStorage.addAttribute(.font, value: newFont, range: attrRange)
                    applyToBackingStorage(range: attrRange) { mappedRange in
                        backingStorage.addAttribute(.font, value: newFont, range: mappedRange)
                    }
                }
            }
        }

        override var foregroundColor: NSColor? {
            get {
                guard localStorage.length > 0 else { return .textColor }
                return localStorage.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor ?? .textColor
            }
            set {
                let range = NSRange(location: 0, length: localStorage.length)
                guard range.length > 0, let color = newValue else { return }
                localStorage.addAttribute(.foregroundColor, value: color, range: range)
                applyToBackingStorage(range: range) { mappedRange in
                    backingStorage.addAttribute(.foregroundColor, value: color, range: mappedRange)
                }
            }
        }
    }

    /// SelectionProxyTextStorage のファクトリメソッド（Document+AppleScript.swift から使用）
    func createSelectionProxy(backingStorage: NSTextStorage, range: NSRange, textView: NSTextView?) -> NSTextStorage {
        return SelectionProxyTextStorage(backingStorage: backingStorage, range: range, textView: textView)
    }

    // MARK: - Properties

    var textStorage: JOTextStorage = JOTextStorage()

    // MARK: - AppleScript Support
    // → Moved to Document+AppleScript.swift

    var documentType: NSAttributedString.DocumentType = .plain
    /// 割合で指定した表の幅の、書き出しが書く値 → 読み込んだときの値 (RTFPercentWidth)。保存時に元の値へ戻す。
    var rtfPercentWidths: [Int: Int] = [:]
    // textView の textContainerInset に適用される (ウィンドウ表示のみ。ページ表示は 0 固定)。
    // JeditΩ と同じ値 (JOWindowController の setTextContainerInset:NSMakeSize(0.0, 5.0))。
    //   width  = 0: 左右はウィンドウ枠との隙間を lineFragmentPadding (5pt) だけにする。
    //   height = 5: 上下に 5pt 空ける。0 だと 1 行目がルーラーやウィンドウ枠に貼り付いて窮屈に見える。
    // 縦書きでも height はビューの上下 (= 行頭・行末側) に効く。
    var containerInset = NSSize(width: 0, height: 5)

    /// ドキュメントのエンコーディング（プレーンテキスト用）
    var documentEncoding: String.Encoding = .utf8

    /// ドキュメントの改行コード（プレーンテキスト用）
    var lineEnding: LineEnding = .lf

    /// BOM（Byte Order Mark）の有無（プレーンテキスト用）
    var hasBOM: Bool = false

    /// 書類を開くときに読み込みの編集の中で全文に当てた基本フォント。
    /// フォント代替で本文のランが分かれるため、ウィンドウ側では「すでに当たっているか」を
    /// 本文から判定できない。これと同じフォントならウィンドウ側は当て直さない。
    /// ウィンドウ側が最初のフォント適用で 1 回だけ使う (applyFontToTextViews)。
    var loadedBasicFont: NSFont?

    /// Word/ODTからインポートした書類かどうか（編集ロック解除時の警告表示に使用）
    var isImportedDocument: Bool = false

    /// Markdownファイルから読み込んだ書類かどうか（保存時にMarkdown形式で保存するために使用）
    var isMarkdownDocument: Bool = false

    /// 整形表示の Markdown の書き込み禁止を解除して、ソースを表示しているか
    var isUnlockedMarkdownSource: Bool = false

    /// 元の Markdown テキスト（将来の拡張用に保持）
    var originalMarkdownText: String?

    /// 読み込んだ Markdown のソースで、まだ整形して本文に入れていないもの。本文は仮の空白だけなので、
    /// これがある間は、本文から作った内容でファイルを上書きしない (`markdownTextToSave`)。
    var markdownSourceAwaitingRender: String?

    /// 画像のフォルダへのアクセスをたずねる帯を、ユーザーが閉じた (この書類では出さない)
    var imageFolderAccessBarDismissed = false

    /// LocalImageFolderAccess.didChangeNotification を受けているか
    var isObservingImageFolderAccess = false

    /// プリセットから適用されたドキュメント設定データ
    var presetData: NewDocData?

    /// 新規書類を作ったプリセットの UTI (設定 > 新規書類 で指定したもの)。
    /// まだ保存していない書類の種類 (Markdown のソースか、カラーリングの言語等) の判定に使う。
    /// ファイルから読んだ書類では nil。複製では元の書類の種類が入る (effectivePathExtension 参照)
    var newDocumentPresetUTI: String?

    /// presetData が変更されたかどうか（保存時に拡張属性を更新するためのフラグ）
    /// false→true への遷移時に NSDocument の dirty も同時に立てる。これにより
    /// 行送り・タブ幅・表示モード・ツールバー設定・執筆目標・印刷設定など、
    /// 「プリセットだけ変更したケース」でも書類が dirty 扱いになり、autosave /
    /// 保存プロンプトの対象になって変更が永続化される。
    /// (true→false は拡張属性書き込み成功後のリセットなので何もしない)
    var presetDataEdited: Bool = false {
        didSet {
            if presetDataEdited && !oldValue {
                updateChangeCount(.changeDone)
            }
        }
    }

    /// Finder ロックファイルの処理済みフラグ（updateChangeCount での重複処理防止用）
    private var isLockedFileHandled: Bool = false

    // MARK: - Cascade Window Position

    /// カスケードオフセットのステップ幅（ピクセル）
    private static let cascadeStep: CGFloat = 22

    /// 現在のカスケードカウント（次に開く書類のオフセット番号）
    private static var cascadeCount: Int = 0

    /// 新規書類のウィンドウ位置にカスケードオフセットを適用する
    /// プリセットの基準位置から cascadeCount に応じて右下にずらした位置を設定する
    func applyCascadeOffsetToPresetData() {
        guard var presetData = self.presetData else { return }
        guard let screen = NSScreen.main else { return }

        let visibleFrame = screen.visibleFrame
        let offset = CGFloat(Document.cascadeCount) * Document.cascadeStep

        let newX = presetData.view.windowX + offset
        // macOS座標系: Y原点は画面下端。カスケードで下に移動 = Y値を減らす
        let newY = presetData.view.windowY - offset

        // 画面外に出るかチェック（右端または下端）
        let windowRight = newX + presetData.view.windowWidth
        if windowRight > visibleFrame.maxX || newY < visibleFrame.minY {
            // 画面外に出る場合はカウントをリセット（プリセットの基準位置を使用）
            Document.cascadeCount = 0
        } else if Document.cascadeCount > 0 {
            // オフセットがある場合のみ位置を変更
            presetData.view.windowX = newX
            presetData.view.windowY = newY
            self.presetData = presetData
        }

        Document.cascadeCount += 1
    }

    /// 印刷パネルアクセサリコントローラ（印刷操作中の保持用）
    private var printAccessoryController: PrintPanelAccessoryController?

    // MARK: - Save Panel Format Selection

    /// Save Panel のフォーマットポップアップで選択されたフォーマットタグ
    /// nil の場合は通常の保存（現在のドキュメントタイプを使用）
    var savePanelFormatTag: Int?

    /// Save Panel のエンコーディングポップアップ参照（プレーンテキスト保存時に使用）
    weak var savePanelEncodingPopUp: NSPopUpButton?

    /// Save Panel の改行コードポップアップ参照（プレーンテキスト保存時に使用）
    weak var savePanelLineEndingPopUp: NSPopUpButton?

    /// Save Panel の BOM チェックボックス参照（プレーンテキスト保存時に使用）
    weak var savePanelBOMCheckbox: NSButton?

    /// Save Panel のフォーマットポップアップ変更時コールバック
    var saveFormatAction: (() -> Void)?

    /// Save Panel のエンコーディングポップアップ変更時コールバック
    var saveEncodingAction: (() -> Void)?

    /// ドキュメント統計情報（Location[Size] タブ表示用）
    var statistics = DocumentStatistics()

    /// エイリアスアタッチメントのセキュリティスコープ付きURL
    /// ドキュメントを閉じる際に stopAccessingSecurityScopedResource() を呼ぶ
    var securityScopedAttachmentURLs: [URL] = []

    /// 書類を開くために借りた親フォルダ等のセキュリティスコープ付き URL。
    /// マルチ検索の結果やタグジャンプのリンクから開いた書類は、書類自身の sandbox
    /// 拡張を持たず、親フォルダのブックマークのスコープだけでアクセスしている。
    /// 開いた直後にスコープを解放すると以後の保存が「そのファイルを含むフォルダに
    /// 書き込むためのアクセス権がありません」で失敗するため、書類を閉じるまで保持する。
    private var borrowedSecurityScopeURLs: [URL] = []

    /// `startAccessingSecurityScopedResource()` 済みの URL を書類に預ける。
    /// 解放 (stopAccessing) は close() で行う。
    func retainBorrowedSecurityScope(_ url: URL) {
        borrowedSecurityScopeURLs.append(url)
    }

    /// RTF → RTFD 変換で作成した .rtfd への書き込み権限を保持する file presenter。
    /// sandbox の「関連ファイル (related items)」は presenter を登録している間だけ
    /// アクセスが許可されるため、書類を閉じるまで登録したまま保持する
    /// (解除すると以降の保存が「アクセス権がありません」で失敗する)。
    var relatedItemPresenter: RelatedItemFilePresenter?

    /// 関連ファイル経由でアクセスしているファイルに保存中かどうか。
    /// この場合 AppKit の安全保存は使えない (同フォルダに一時ファイルを作れないため)。
    var usesRelatedItemAccessForSaving: Bool {
        return relatedItemPresenter != nil
    }

    /// フォントフォールバック復帰用のDelegate
    private var fontFallbackRecoveryDelegate: FontFallbackRecoveryDelegate?

    /// RTF/RTFDファイルから読み込んだ document attributes のプロパティ
    /// 拡張属性読み込み後に適用するために一時保存
    var loadedDocumentAttributeProperties: NewDocData.PropertiesData?

    /// RTF/RTFDファイルから読み込んだ document attributes のビュー・ページ設定
    /// 拡張属性読み込み後に適用するために一時保存（Document Attributesを優先するため）
    var loadedDocumentAttributeViewSettings: [NSAttributedString.DocumentAttributeKey: Any]?

    /// 新規ドキュメントの表示名（fileURLがない場合に使用）
    var untitledDocumentName: String?

    /// ユーザが明示的に保存 (Save / Save As) を完了した、または既存ファイルを
    /// 開いて読み込み済みの書類かどうか。
    /// 初期値 false。以下で true になる:
    ///   - read(from:ofType:) 系で既存ファイルを読み込んだ
    ///   - save(to:ofType:for:) で saveOperation == .saveOperation /
    ///     .saveAsOperation が成功した
    /// これは autosave (autosaveInPlaceOperation 等) では true にならない。
    /// → 「サービスメニューから新規書類として開いた直後で、まだ手動保存して
    ///    いない状態」を確実に false として判定できる
    /// (untitledDocumentName / fileURL は autosave 経路で書き換わるため、
    ///  これらだけで判定すると不安定になる)。
    var hasBeenUserSaved: Bool = false

    /// 最後に自分が読み書きしたときのディスク上の内容 (サイズ + SHA-256)。
    /// クラウド同期 (OneDrive などの File Provider) が保存直後にファイルの更新日時や
    /// ファイル ID だけを変えると、NSDocument は「外部で変更された」と判断して編集済み
    /// でない書類を黙って読み直す (選択範囲が先頭へ飛び、Undo も消える)。内容が自分の
    /// 保存したものと同じならその読み直しを省くための照合材料。
    /// presentedItemDidChange (ファイルプレゼンタのキュー) と保存スレッドからも
    /// 触るのでロックで守る。詳細は Document+ExternalChange.swift。
    nonisolated let diskContentSnapshotLock = OSAllocatedUnfairLock<DiskContentSnapshot?>(initialState: nil)

    /// この Mac で最近保存した編集。届いた内容にそれが入っていなければ、保存済みでも、黙って読み直さずにたずねる。
    /// 保存する側とファイルプレゼンタのスレッドからも触るのでロックで守る。Document+ExternalChange.swift。
    nonisolated let savedEditsLock = OSAllocatedUnfairLock(initialState: SavedEditHistory())

    /// ほかの書き手が協調書き込み (NSFileCoordinator) をしている間と、そのあと NSDocument が
    /// 読み直すまでの状態。ファイルプレゼンタのキューからも触る。Document+ExternalChange.swift。
    nonisolated let coordinatedWriteLock = OSAllocatedUnfairLock(initialState: CoordinatedWriteState())

    /// 外の変更と未保存の入力の、どちらを残すかをたずねている間の状態。たずねていなければ nil。
    var externalChangeQuestion: ExternalChangeQuestion?

    /// たずねた答えに従って、外の変更を自分の変更内容で上書きしている最中か。
    var isKeepingOwnChanges = false

    /// ファイルから読んだ内容を、まだ一度も上書きしていない。最初に上書きする前に、バージョンに残す。
    /// 保存する側のスレッドからも触るのでロックで守る。Document+ExternalChange.swift。
    nonisolated let hasUnpreservedOriginalLock = OSAllocatedUnfairLock(initialState: false)

    /// 外の変更をバージョンに残せなくても上書きしてよいと利用者が答え、その保存をしている最中か。
    var allowsOverwritingUnpreservedChange = false

    /// 保存処理が自分で行う読み直し (プレーン⇄リッチ変換後) の最中かどうか。
    /// この読み直しは内容が同じでも書類状態を組み直すのが目的なので、
    /// 「内容が同じなら読み直さない」判定から外す。
    var isPerformingInternalRevert = false

    /// Markdown のソースを編集している書類の読み直しの最中か。整形した表示に切り替えずに、ソースのまま読む。
    nonisolated(unsafe) var isReloadingMarkdownSource = false

    /// 新規ドキュメントのシリアル番号管理（日付別）
    private static var dailySerialNumbers: [String: Int] = [:]
    /// 新規ドキュメントの通し番号（Untitled用）
    private static var untitledCounter: Int = 0

    // MARK: - Initialization

    /// Duplicate 時に元の書類の presetData を新しい書類へ引き渡すための一時変数
    static var duplicatingPresetData: NewDocData?

    override init() {
        super.init()
        setupFontFallbackRecoveryDelegate()

        if let sourceData = Self.duplicatingPresetData {
            // Duplicate 中: 元の書類の presetData を適用
            applyPresetData(sourceData)
        } else if let selectedPreset = DocumentPresetManager.shared.selectedPreset() {
            // 通常の新規書類作成: Preferences のプリセットを適用
            applyPresetData(selectedPreset.data)
            newDocumentPresetUTI = selectedPreset.uti
        }

        // NSDocumentのfileTypeをdocumentTypeに応じて設定
        // これにより保存時に正しいファイルタイプが使用される
        updateFileTypeFromDocumentType()
    }

    /// Save Panel のフォーマットタグに基づいてドキュメントタイプを更新
    private func applyFormatTagForSave(_ formatTag: Int) {
        switch formatTag {
        case 0: // Plain Text
            documentType = .plain
            isMarkdownDocument = false
            // Save Panel のエンコーディング設定を適用
            if let encodingCell = savePanelEncodingPopUp?.cell as? NSPopUpButtonCell,
               let selectedItem = encodingCell.selectedItem,
               let enc = selectedItem.representedObject as? NSNumber {
                let rawValue = enc.uintValue
                if rawValue != NoStringEncoding {
                    documentEncoding = String.Encoding(rawValue: UInt(rawValue))
                }
            }
            // 改行コード
            if let lineEndingTag = savePanelLineEndingPopUp?.selectedTag() {
                lineEnding = LineEnding(rawValue: lineEndingTag) ?? .lf
            }
            // BOM
            hasBOM = savePanelBOMCheckbox?.state == .on
        case 1: // RTF
            documentType = .rtf
            isMarkdownDocument = false
        case 2: // RTFD
            documentType = .rtfd
            isMarkdownDocument = false
        case 3, 4, 5, 6: // Word/ODT — 内部的には RTF として管理
            documentType = .rtf
            isMarkdownDocument = false
        case 7: // Markdown
            // Markdown でない書類から変えるときは、UTF-8・LF・BOM なしにする。リッチテキストの書類には
            // 新規書類の設定などの、ユーザーがこのファイルに選んだのではない値が入っていることがある
            if !isMarkdownDocument && !isMarkdownSource {
                documentEncoding = .utf8
                lineEnding = .lf
                hasBOM = false
            }
            documentType = .rtf
            isMarkdownDocument = true
        default:
            break
        }
        updateFileTypeFromDocumentType()
    }

    /// documentTypeに応じてNSDocumentのfileTypeを更新
    func updateFileTypeFromDocumentType() {
        switch documentType {
        case .rtf:
            fileType = "public.rtf"
        case .rtfd:
            fileType = "com.apple.rtfd"
        case .plain:
            fileType = "public.plain-text"
        default:
            fileType = "public.rtf"
        }
    }

    /// フォントフォールバック復帰Delegateをセットアップ
    private func setupFontFallbackRecoveryDelegate() {
        fontFallbackRecoveryDelegate = FontFallbackRecoveryDelegate(document: self)
        textStorage.delegate = fontFallbackRecoveryDelegate
    }

    override nonisolated class var autosavesInPlace: Bool {
        return true
    }

    // MARK: - Autosaving While Typing

    /// 入力中の定期自動保存を抑止する (環境設定「入力中は自動保存しない」)。
    ///
    /// AppKit は autosavesInPlace の書類を 2 つの目的でここへ流す。引数
    /// `autosavingIsImplicitlyCancellable` がそれを区別する唯一の手掛かりで、
    ///
    /// - `true`  … 入力中の定期自動保存。NSDocumentController の定期スイープから
    ///              呼ばれる (実測で最後の打鍵から約 8 秒後)。止めたいのはこれ。
    /// - `false` … 書類を閉じるとき・アプリを終了するときの保存。
    ///              `canCloseDocumentWithDelegate:` が autosavesInPlace かつ fileURL が
    ///              ある書類に対して `autosaveWithImplicitCancellability:NO` を呼ぶ
    ///              (AppKit のヘッダに明記されている)。これは絶対に止めてはいけない。
    ///
    /// `scheduleAutosaving()` はこの用途では梃子にならない。同メソッドが起点となる
    /// `autosaveDocumentWithDelegate:` は「autosavesInPlace = YES で導入された自動保存には
    /// 使われない」と AppKit のヘッダに明記されており、実測でも抑止しても定期保存は走った。
    ///
    /// 無題書類 (fileURL == nil) は素通しする。書き込み先が
    /// ~/Library/Autosave Information 内のドラフトでユーザーのファイルを変更せず、
    /// クラッシュ・強制終了時の唯一の救済だからである。
    override func autosave(withImplicitCancellability autosavingIsImplicitlyCancellable: Bool,
                           completionHandler: @escaping (Error?) -> Void) {
        // どちらの内容を残すかをたずねている間は書き込まない。閉じる・終了するための保存は、
        // 答えるまで取りやめさせる。
        if externalChangeQuestion != nil {
            completionHandler(autosavingIsImplicitlyCancellable ? nil : CocoaError(.userCancelled))
            return
        }
        if autosavingIsImplicitlyCancellable, fileURL != nil,
           UserDefaults.standard.bool(forKey: UserDefaults.Keys.disableAutosaveWhileTyping) {
            // 保存しなかったが失敗ではない。hasUnautosavedChanges は true のまま残り、
            // クローズ時の autosaveWithImplicitCancellability:NO で実際に書き込まれる。
            completionHandler(nil)
            return
        }
        super.autosave(withImplicitCancellability: autosavingIsImplicitlyCancellable,
                       completionHandler: completionHandler)
    }

    /// クローズボタンの「未保存」ドット (`NSWindow.isDocumentEdited`) を実際の編集状態に合わせる。
    ///
    /// autosavesInPlace の書類では AppKit はこのドットを立てない (放っておいても
    /// 保存されるため)。「入力中は自動保存しない」が有効なときは未保存の変更が
    /// ディスクに反映されない時間が生まれ、ユーザーから見て未保存かどうかの手掛かりが
    /// 何もなくなるため、その間だけ自前でドットを出す。設定が無効のときは AppKit の
    /// 既定 (ドットなし) に戻す。
    ///
    /// `isDocumentEdited` は読み取り専用の同梱ヘルプでは常に false を返すオーバーライドが
    /// あるため、ヘルプにドットが出ることはない。
    func updateWindowEditedIndicator() {
        let showsDot = UserDefaults.standard.bool(forKey: UserDefaults.Keys.disableAutosaveWhileTyping)
            && isDocumentEdited
        for wc in windowControllers {
            guard let window = wc.window, window.isDocumentEdited != showsDot else { continue }
            window.isDocumentEdited = showsDot
        }
    }

    /// ファイルが実際にロックされている（Finder ロック = immutable、または
    /// POSIX 的に書き込み不可）かどうかを返す。
    /// NSDocument.isLocked は sandbox 環境によっては親フォルダの xattr 読み取り
    /// 拒否などで誤って true になることがある (App Store 署名版 + 特定マシンで
    /// 確認)。isLocked を信じて変更カウントを抑制すると、書類が「未編集」扱いに
    /// なり終了時の自動保存が走らずサイレントなデータ損失につながるため、
    /// 実ファイル属性で裏取りする。
    private var isFileActuallyLocked: Bool {
        guard let url = fileURL else { return false }
        if let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
           (attrs[.immutable] as? Bool) == true {
            return true
        }
        return !FileManager.default.isWritableFile(atPath: url.path)
    }

    // MARK: - Bundled Help Documents

    /// この書類がアプリ同梱のヘルプ/Tips (Application Support/Jedit/Help/ 配下) かどうか。
    /// EditorWindowController からも参照する (同梱ヘルプは前回位置の復元をしない等)。
    var isBundledHelpDocument: Bool {
        guard let url = fileURL,
              let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else {
            return false
        }
        let helpDirPath = appSupport.appendingPathComponent("Jedit/Help", isDirectory: true)
            .resolvingSymlinksInPath().path
        let filePath = url.resolvingSymlinksInPath().path
        return filePath.hasPrefix(helpDirPath + "/")
    }

    /// 同梱ヘルプ/Tips が読み取り専用表示中かどうか。
    /// この間はどの経路からも書類を「編集済み」にしない (dirty 化ブロック +
    /// isDocumentEdited / hasUnautosavedChanges を false 固定)。
    /// 同梱マニュアルはユーザーデータではなく zip から再生成可能なため、閉じる時の
    /// 保存確認・自動保存・バージョン退避 (サンドボックス環境で DocumentRevisions の
    /// rename エラーになる) は一切不要。TestFlight の特定環境でのみ「編集済み」の
    /// まま開く症状 (ローカル未再現) に対する恒久対策。
    /// ユーザーが編集ロックを解除した場合 (preventEditing=false) は通常書類として
    /// 振る舞い、編集・保存も従来どおり可能。
    private var isReadOnlyBundledHelp: Bool {
        guard presetData?.view.preventEditing == true else { return false }
        return isBundledHelpDocument
    }

    override var isDocumentEdited: Bool {
        if isReadOnlyBundledHelp { return false }
        return super.isDocumentEdited
    }

    override var hasUnautosavedChanges: Bool {
        if isReadOnlyBundledHelp { return false }
        return super.hasUnautosavedChanges
    }

    /// 変更カウントの診断ログ (全書類対象)。
    /// TestFlight 特定環境でのみ再現する「編集済みで開く」問題の原因特定用。
    /// 再現環境で `log show --last 30m --predicate 'subsystem == "jp.co.artman21.Jedit"'`
    /// を実行して回収する。原因確定後に削除予定。
    private func logChangeCountDiagnostics(_ change: NSDocument.ChangeType) {
        let name: String
        switch change {
        case .changeDone: name = "done"
        case .changeUndone: name = "undone"
        case .changeRedone: name = "redone"
        case .changeCleared: name = "cleared"
        case .changeReadOtherContents: name = "readOtherContents"
        case .changeAutosaved: name = "autosaved"
        case .changeDiscardable: name = "discardable"
        @unknown default: name = "raw:\(change.rawValue)"
        }
        let logger = Logger(subsystem: "jp.co.artman21.Jedit", category: "changecount")
        logger.error("updateChangeCount(\(name, privacy: .public)) doc=\(self.fileURL?.lastPathComponent ?? "?", privacy: .public) isLocked=\(self.isLocked) fileLocked=\(self.isFileActuallyLocked) editedBefore=\(super.isDocumentEdited)")
        // 「未編集 → dirty 化」の遷移のみスタックを記録 (犯人特定にはこの遷移が重要。
        //  編集中の連続 changeDone にスタックを付けるとログが膨大になるため抑制)
        if change != .changeCleared && change != .changeAutosaved && change != .changeUndone,
           !super.isDocumentEdited {
            for (i, frame) in Thread.callStackSymbols.dropFirst(2).prefix(12).enumerated() {
                logger.error("  #\(i) \(frame, privacy: .public)")
            }
        }
    }

    /// 同梱ヘルプ/Tips の状態スナップショットを診断ログに記録する。
    /// showWindows 直後と 3 秒後 (非同期の状態復元完了後) に呼び、
    /// 「編集済み」フラグがいつ・どの経路で立つのかを切り分ける。
    /// updateChangeCount のログが 1 件も無いのに editedSuper=true になっていれば、
    /// AppKit 内部経路 (updateChangeCount を経由しない) で dirty 化している証拠になる。
    func logBundledHelpState(context: String) {
        guard isBundledHelpDocument else { return }
        let logger = Logger(subsystem: "jp.co.artman21.Jedit", category: "helpstate")
        let writable = fileURL.map { FileManager.default.isWritableFile(atPath: $0.path) } ?? false
        logger.error("[\(context, privacy: .public)] doc=\(self.fileURL?.lastPathComponent ?? "?", privacy: .public) isLocked=\(self.isLocked) fileWritable=\(writable) editedSuper=\(super.isDocumentEdited) preventEditing=\(self.presetData?.view.preventEditing == true)")
    }

    /// Finder でロックされたファイルの場合は「dirty 化する方向」の変更カウント更新を
    /// ブロックし、_checkAutosavingThenUpdateChangeCount: による autosave 安全性チェック
    /// （Unlock/Duplicate/Cancel ダイアログ）の発生を防ぐ。
    ///
    /// ただし `.changeCleared`（編集フラグを下げる操作）はロック状態に関わらず常に通す。
    /// clear は autosave もデータ損失も引き起こさないため、ブロックする理由がない
    /// （AppKit 自身も保存成功後に毎回 `.changeCleared` を呼ぶ）。むしろブロックすると、
    /// ロード時に AppKit が一瞬立てる編集フラグ（_endTopLevelGroupings 由来）を
    /// finishInitialLoading の `.changeCleared` でリセットできず、読み取り専用書類が
    /// 「編集済み」で開いてしまう。とりわけサンドボックス署名版では isLocked の誤検知
    /// （親フォルダ xattr 読み取り拒否）でロック判定がロード後に true へ切り替わり、
    /// 「ロード時の changeDone は通る → 直後の changeCleared だけブロックされる」という
    /// 非対称が起きるため、読み取り専用書類全般で発生しうる（ヘルプファイルで再現）。
    override func updateChangeCount(_ change: NSDocument.ChangeType) {
        // 診断: 変更カウント呼び出しを記録 (全書類対象)
        logChangeCountDiagnostics(change)

        // 「未保存」ドットは以降のどの経路を通っても最後に実状態へ合わせる
        // (このメソッドは途中 return が多く、super を呼ばない経路もある)
        defer { updateWindowEditedIndicator() }

        // 編集フラグを下げる clear はロック状態に関わらず常に通す
        if change == .changeCleared {
            super.updateChangeCount(change)
            return
        }

        // 同梱ヘルプ/Tips は読み取り専用表示中はいかなる経路でも dirty 化させない
        if isReadOnlyBundledHelp {
            return
        }

        // ロード完了 (finishInitialLoading の clear) 後に遅延着弾する AppKit 内部の
        // spurious changeDone を 1 発だけ吸収する。実編集は textStorage 編集
        // (noteTextStorageEdited) を伴うため吸収されない。これを通すと
        // 「開いただけで編集済み」になる (遅いマシンの TestFlight ログで確定)。
        if change == .changeDone, swallowNextSpuriousChangeDone, !isDocumentEdited,
           let armedAt = spuriousSwallowArmedAt,
           Date().timeIntervalSince(armedAt) < Self.spuriousSwallowTTL {
            swallowNextSpuriousChangeDone = false
            Logger(subsystem: "jp.co.artman21.Jedit", category: "changecount")
                .error("swallowed spurious load-time changeDone doc=\(self.fileURL?.lastPathComponent ?? "?", privacy: .public)")
            return
        }

        if self.isLocked, isFileActuallyLocked {
            if !isLockedFileHandled {
                // 初回のみ編集ロック処理を実行
                isLockedFileHandled = true
                presetData?.view.preventEditing = true
                for wc in windowControllers {
                    if let editorWC = wc as? EditorWindowController {
                        editorWC.setAllTextViewsEditable(false)
                    }
                }
            }
            return  // ロック中は dirty 化する変更カウント更新をブロック → autosave チェックが発生しない
        }
        super.updateChangeCount(change)
    }

    override func close() {
        // 未保存変更のデータ損失に対する最終安全網。
        // autosavesInPlace のアプリでは保存済み書類のクローズ時に AppKit が
        // 自動保存するため、ここに到達した時点で isDocumentEdited が true なのは
        // 「自動保存が失敗または暗黙キャンセルされた」場合のみ (App Store 署名版 +
        // 特定マシンで sandbox 拒否により発生することを確認)。その場合は安全保存を
        // 経由しない直接書き込みで内容を退避してから閉じる。
        // fileURL が nil の書類 (無題ドラフトの破棄) は対象外。
        if isDocumentEdited, let url = fileURL,
           documentType != .rtfd || usesRelatedItemAccessForSaving,
           let typeName = fileType {
            do {
                if documentType == .rtfd {
                    try writeRTFDPackageAtomically(to: url, ofType: typeName)
                } else {
                    try self.write(to: url, ofType: typeName, for: .saveOperation, originalContentsURL: nil)
                }
                Logger(subsystem: "jp.co.artman21.Jedit", category: "save")
                    .error("unsaved changes rescued by direct write at close: \(url.path, privacy: .public)")
                Self.cleanupSafeSaveLeftovers(for: url)
            } catch {
                Logger(subsystem: "jp.co.artman21.Jedit", category: "save")
                    .error("direct write at close failed: \(String(describing: error), privacy: .public)")
            }
        }

        // エイリアスアタッチメントのセキュリティスコープ付きリソースを解放
        for url in securityScopedAttachmentURLs {
            url.stopAccessingSecurityScopedResource()
        }
        securityScopedAttachmentURLs.removeAll()

        // 書類を開くために借りたスコープを解放する (上の退避書き込みより後で)
        for url in borrowedSecurityScopeURLs {
            url.stopAccessingSecurityScopedResource()
        }
        borrowedSecurityScopeURLs.removeAll()

        // RTF → RTFD 変換で登録した file presenter を解除する
        if let presenter = relatedItemPresenter {
            NSFileCoordinator.removeFilePresenter(presenter)
            relatedItemPresenter = nil
        }
        super.close()
    }

    // MARK: - Window Controllers

    override func makeWindowControllers() {
        // Document.xibからEditorWindowControllerを読み込む
        let windowController = EditorWindowController(windowNibName: NSNib.Name("Document"))
        // 既存ファイルの場合、保存されたウィンドウ位置を使用するためカスケードを無効化
        // （shouldCascadeWindows のデフォルトは true で、showWindows() 時にウィンドウ位置が
        //   ずらされてしまい、保存位置ではなくデフォルト位置に一瞬表示される原因になる）
        if fileURL != nil {
            windowController.shouldCascadeWindows = false
        }
        self.addWindowController(windowController)
    }

    override func showWindows() {
        // ウィンドウ表示前にプリセットフレームを適用
        // （windowDidLoad の時点では document が関連付けられていない場合があり、
        //   applyPresetData() でフレームが設定されないことがある。
        //   showWindows() の時点では確実に presetData にアクセスできるため、
        //   ここでフレームを設定してからウィンドウを表示する）
        if let presetData = self.presetData {
            let viewData = presetData.view
            for windowController in windowControllers {
                guard let window = windowController.window else { continue }
                window.setFrameAutosaveName("")
                // 既存ウィンドウにタブとして合流する場合は保存位置を適用しない
                // （macOS が自動的に既存タブグループのフレームに合わせる）
                if EditorWindowController.shouldSkipPresetFrameForTabbing(window: window) {
                    continue
                }
                let newFrame = NSRect(
                    x: viewData.windowX,
                    y: viewData.windowY,
                    width: viewData.windowWidth,
                    height: viewData.windowHeight
                )
                window.setFrame(newFrame, display: false)
            }
        }
        super.showWindows()

        // Markdownドキュメントの場合、ウインドウ表示後にMarkdownを再パースして
        // textStorageを再設定する。readMarkdownDocumentはウインドウ作成前に実行
        // されるため、NSTextTableのレイアウトが正しいビュー幅なしで計算される。
        // ウインドウ表示後に再パースすることで、正しいビュー幅でテーブルが配置される。
        // Markdownドキュメントの場合、ウインドウ表示後にパースを実行
        // readMarkdownDocumentではパースせず生テキストのみ保存しているため、
        // ここでテキストコンテナサイズが確定した状態でパースする
        // リモート画像の非同期読み込みと、読めないローカル画像の帯も
        // renderMarkdownFromSource が受け持つ (Document+MarkdownImageAccess.swift)
        if isMarkdownDocument, originalMarkdownText != nil {
            renderMarkdownFromSource()
        }

        // 診断: 同梱ヘルプ/Tips の初期状態を記録 (「編集済みで開く」問題の調査用)。
        // 表示直後と、非同期の状態復元 (選択範囲・スクロール・ブックマーク) が
        // 完了しているはずの 3 秒後の 2 回記録し、フラグが立つタイミングを切り分ける。
        if isBundledHelpDocument {
            logBundledHelpState(context: "showWindows")
            DispatchQueue.main.asyncAfter(deadline: .now() + 3.0) { [weak self] in
                self?.logBundledHelpState(context: "showWindows+3s")
            }
        }
    }

    override func windowControllerDidLoadNib(_ windowController: NSWindowController) {
        super.windowControllerDidLoadNib(windowController)

        // TextStorageを設定
        // ウィンドウコントローラーのcontentViewからNSTextViewを探して、textStorageを設定する
        if let window = windowController.window,
           let contentView = window.contentView {
            if let textView = findTextView(in: contentView) {
                textView.layoutManager?.replaceTextStorage(textStorage)
            }
        }

        // プリセットデータがあればEditorWindowControllerに適用を依頼
        // （windowDidLoadの時点ではdocumentがまだ関連付けられていないため、ここで呼び出す）
        if presetData != nil, let editorWC = windowController as? EditorWindowController {
            editorWC.applyPresetData()
        }

        // SidebarPaneProvider のサイドバー差し込みを試みる
        // （windowDidLoad で document 未関連付けだったケースの保険）
        if let editorWC = windowController as? EditorWindowController {
            editorWC.installSidebarPaneIfNeeded()
        }

        // ウィンドウ復元のために復元状態を保存対象としてマーク
        invalidateRestorableState()
        windowController.window?.invalidateRestorableState()
    }

    /// ファイル読み込み〜初期設定完了後の "Edited" マーク解除をスケジュールする。
    /// EditorWindowController.windowDidLoad() の最後から呼ばれる。
    /// perform(_:with:afterDelay:) で次のイベントループに遅延実行し、
    /// _endTopLevelGroupings による changeDone 発火後に変更カウントをリセットする。
    func scheduleFinishInitialLoading() {
        perform(#selector(finishInitialLoading), with: nil, afterDelay: 0)
    }

    @objc private func finishInitialLoading() {
        updateChangeCount(.changeCleared)
        // AppKit はロード時の内部編集による changeDone を
        // _checkAutosavingThenUpdateChangeCount 経由で「遅延」して届けることがあり、
        // 遅いマシン (画像の多い RTFD 等) ではこの clear の 100ms 以上後に着弾して
        // 書類が「編集済み」で開いてしまう (TestFlight ユーザーログで確定。
        // 速いマシンでは clear より先に着弾するため見えない)。
        // clear 後に届く「最初の1発」の spurious done を吸収するために武装する。
        // 実際のユーザー編集は textStorage 編集を伴う (didProcessEditing で解除)
        // ため誤って吸収しない。さらに短い有効期限を設け、期限後のユーザー操作
        // (属性のみの編集等、文字編集を伴わない changeDone) を誤って吸収しない。
        swallowNextSpuriousChangeDone = true
        spuriousSwallowArmedAt = Date()
    }

    /// finishInitialLoading 後に遅延着弾する AppKit 内部の spurious changeDone を
    /// 1 発だけ吸収するためのフラグ。textStorage が実際に編集されたら解除する。
    private var swallowNextSpuriousChangeDone = false

    /// 吸収フラグを武装した時刻。有効期限 (spuriousSwallowTTL) を過ぎたら吸収しない。
    /// 速いマシンでは spurious done が clear より先に着弾しフラグが残留するため、
    /// 期限なしだと後刻のユーザー操作 (例: 選択範囲のボールド化 = 属性のみの編集) の
    /// changeDone を 1 発食ってしまい、保存確認が出ないデータ損失リスクになる。
    private var spuriousSwallowArmedAt: Date?

    /// spurious changeDone 吸収の有効期限 (秒)。ユーザーログでは clear の
    /// 約 120ms 後に着弾。大きな書類でのばらつきに余裕を持たせつつ、
    /// 人間の操作が始まる前に確実に失効する長さにする。
    private static let spuriousSwallowTTL: TimeInterval = 2.0

    /// textStorage が実際に編集された時に FontFallbackRecoveryDelegate から呼ばれる。
    /// 以降の changeDone は実編集由来とみなし、spurious 吸収を解除する。
    func noteTextStorageEdited() {
        swallowNextSpuriousChangeDone = false
    }

    /// サービスメニュー等でプログラム的に内容を流し込んだ新規書類を「編集済み」と
    /// して確定する。`scheduleFinishInitialLoading()` が次のランループで予約している
    /// 初期ロード完了クリア (`finishInitialLoading` の `.changeCleared`) に打ち消され
    /// ると、未保存の内容があるのに保存確認なしで閉じられてしまう。保留中のクリアを
    /// キャンセルしてから `.changeDone` を立てることで、閉じる際に保存を問い合わせる。
    func markProgrammaticContentAsEdited() {
        NSObject.cancelPreviousPerformRequests(
            withTarget: self,
            selector: #selector(finishInitialLoading),
            object: nil)
        updateChangeCount(.changeDone)
    }

    // MARK: - Helper Methods

    private func findTextView(in view: NSView) -> NSTextView? {
        if let textView = view as? NSTextView {
            return textView
        }

        for subview in view.subviews {
            if let textView = findTextView(in: subview) {
                return textView
            }
        }

        return nil
    }

    // MARK: - Reading and Writing
    // → Moved to Document+FileIO.swift

    // MARK: - Encoding Selection
    // → Moved to Document+Export.swift

    // MARK: - Preset Data Application

    /// プリセットデータを適用する（ドキュメント作成時に一度だけ呼ばれる）
    /// Note: プリセットデータはコピーされ、以降Preferencesの変更とは同期しない
    func applyPresetData(_ data: NewDocData) {
        self.presetData = data

        // ドキュメントタイプを設定
        if data.format.richText {
            self.documentType = .rtf
        } else {
            self.documentType = .plain

            // プレーンテキストの場合のみ、エンコーディング・改行コード・BOMを設定
            // エンコーディングを設定
            // プリセットには他アプリ由来の値が入ることがあるため検証する。
            // 実在しない値をそのまま使うと保存のたびに変換失敗の警告が出る。
            let presetEncoding = String.Encoding(rawValue: data.format.textEncoding)
            self.documentEncoding = EncodingManager.isValidEncoding(presetEncoding) ? presetEncoding : .utf8

            // 改行コードを設定（NewDocData.FormatData.LineEndingType → LineEnding）
            switch data.format.lineEndingType {
            case .lf:
                self.lineEnding = .lf
            case .cr:
                self.lineEnding = .cr
            case .crlf:
                self.lineEnding = .crlf
            }

            // BOMを設定
            self.hasBOM = data.format.bom
        }

        // printInfo を適用（用紙サイズ、向き、マージンなど）
        if let printInfoData = data.printInfo {
            printInfoData.apply(to: self.printInfo)
        }

        // 新規ドキュメント（fileURLがnil）の場合、ドキュメント名をリセット
        // （displayName getterで遅延生成される）
        if fileURL == nil {
            untitledDocumentName = nil
        }

        // TextStorageに行折り返しタイプを設定
        textStorage.setLineBreakingType(data.format.wordWrappingType.rawValue)
    }

    // MARK: - Duplicate
    // → Moved to Document+Export.swift

    // MARK: - Extended Attributes for Preset Data

    /// 保存完了後にプリセットデータを拡張属性に書き込む
    override func save(to url: URL, ofType typeName: String, for saveOperation: NSDocument.SaveOperationType, completionHandler: @escaping (Error?) -> Void) {
        // どちらの内容を残すかをたずねている間は、書類のファイルに書き込まない
        if externalChangeQuestion != nil, saveOperation == .saveOperation || saveOperation == .autosaveInPlaceOperation {
            completionHandler(CocoaError(.userCancelled))
            return
        }

        // 保存前にプリセットデータを現在のウィンドウ状態で更新
        updatePresetDataFromCurrentState()

        // Save Panel の選択値が有効なのはパネル経由の保存 (.saveAsOperation) のみ。
        // パネルをキャンセルすると savePanelFormatTag が残留するため、上書き保存
        // (Cmd+S) では入口で破棄する。これを怠ると dataForPlainText のパネル値優先が
        // 誤発動する (autosave 系では破棄しない: パネル表示中に autosave が走ると
        // 確定前のタグが消えてしまうため)。
        if saveOperation == .saveOperation {
            savePanelFormatTag = nil
        }

        // Save Panel のフォーマット選択に基づいてドキュメントタイプを変更（Save As のみ）
        // 保存成功時はそのまま採用してファイルと書類状態を一致させ、失敗時のみ復元する
        let originalDocumentType = self.documentType
        let originalIsMarkdownDocument = self.isMarkdownDocument
        let originalEncoding = self.documentEncoding
        let originalLineEnding = self.lineEnding
        let originalHasBOM = self.hasBOM
        let originalFileType = self.fileType
        var formatChanged = false

        if let formatTag = savePanelFormatTag, saveOperation == .saveAsOperation {
            applyFormatTagForSave(formatTag)
            // savePanelFormatTag は prepareSavePanel で毎回（ユーザーがフォーマットを
            // 変更していなくても）現在のフォーマットでセットされるため、Save As のたびに
            // 非nilになる。無条件に formatChanged=true にすると、フォーマット未変更でも
            // 保存成功後に documentTypeDidChange 通知が飛び、updateTextColorForAppearance が
            // 背景色を上書き（空色→白）し、さらに textStorage を保存完了ハンドラ内で
            // 書き換える副作用が出る（プレーン書類の背景色消失・終了時のデータ損失）。
            // 実際に書類のフォーマット状態が変化した場合のみ true にする。
            formatChanged = self.documentType != originalDocumentType
                || self.isMarkdownDocument != originalIsMarkdownDocument
                || self.documentEncoding != originalEncoding
                || self.lineEnding != originalLineEnding
                || self.hasBOM != originalHasBOM
                || self.fileType != originalFileType
        }

        // ユーザーが明示的に保存する場合、super.save() を呼ぶ前に untitledDocumentName を
        // クリアする。NSDocument 内部で fileURL がセットされると KVO 経由で displayName が
        // 参照されるが、そのとき untitledDocumentName が残っていると正しいファイル名ではなく
        // カスタム名が返されてしまい、NSDocument の内部的な rename 処理と競合する。
        // 保存失敗時は復元する。
        let savedUntitledName = self.untitledDocumentName
        if saveOperation == .saveOperation || saveOperation == .saveAsOperation {
            self.untitledDocumentName = nil
        }

        super.save(to: url, ofType: typeName, for: saveOperation) { [weak self] error in
            guard let self = self else {
                completionHandler(error)
                return
            }

            var effectiveError = error

            // 「アクセス権がありません」(NSFileWriteNoPermissionError) での保存失敗に
            // 対する保険。上書き保存自体は writeSafely オーバーライドで安全保存を回避
            // しているが、その前段 (autosaveInPlace 前のバージョン保全等) で sandbox が
            // リンク操作を forbidden-link-priv で拒否し 513 になる経路が残るため、
            // 保存パイプラインの最終出口でも捕捉して直接書き込みでリトライする。
            // 対象は既存ファイルへの上書き (.saveOperation / .autosaveInPlaceOperation)
            // のみ。RTFD はパッケージのため直接上書きできず対象外。
            if let nsError = effectiveError as NSError?,
               nsError.domain == NSCocoaErrorDomain,
               nsError.code == NSFileWriteNoPermissionError,
               saveOperation == .saveOperation || saveOperation == .autosaveInPlaceOperation,
               self.documentType != .rtfd {
                do {
                    try self.preserveExternalChangeBeforeOverwriting(at: url)
                    try self.write(to: url, ofType: typeName, for: saveOperation, originalContentsURL: nil)
                    // 安全保存を経由していないため、NSDocument の保存後処理に相当する
                    // 内部状態の更新を自前で行う
                    if let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
                       let modDate = attrs[.modificationDate] as? Date {
                        self.fileModificationDate = modDate
                    }
                    if saveOperation == .saveOperation {
                        self.updateChangeCount(.changeCleared)
                    }
                    Logger(subsystem: "jp.co.artman21.Jedit", category: "save")
                        .error("save rescued by direct write after NSFileWriteNoPermissionError: \(url.path, privacy: .public)")
                    effectiveError = nil
                    self.recordDiskContentSnapshot(of: url, reason: "save rescue")
                    Self.cleanupSafeSaveLeftovers(for: url)
                } catch let rescueError {
                    Logger(subsystem: "jp.co.artman21.Jedit", category: "save")
                        .error("direct write rescue failed: \(String(describing: rescueError), privacy: .public)")
                }
            }

            if effectiveError == nil {
                // 保存成功後にプリセットデータを拡張属性に書き込む。
                // - 通常の保存 / Save As / autosaveInPlace: self.fileURL に書き込む
                //   (super.save の内部で一時ファイル → final URL への atomic rename が
                //    完了しているため、final URL に xattr を載せて安全)
                // - autosaveElsewhere (未保存書類の autosave): fileURL は nil なので、
                //   autosavedContentsFileURL (= autosave 先 URL) に書き込む。これがないと
                //   再起動後の復元で preset が失われ、組み込み default にフォールバックする
                //   (rich text なのに plain text の設定で開く等の不具合になる)。
                let xattrURL: URL? = (saveOperation == .autosaveElsewhereOperation)
                    ? (self.autosavedContentsFileURL ?? url)
                    : self.fileURL
                if let xattrURL = xattrURL {
                    self.writePresetDataToExtendedAttribute(at: xattrURL)

                    // プレーンテキストは標準の com.apple.TextEncoding 拡張属性にも
                    // エンコーディングを書き込む。これがないと再オープン時の判定は
                    // 自動判定に頼ることになり、日本語(Mac OS)と日本語(Windows)のような
                    // Shift-JIS 系の近似エンコーディングが内容次第で入れ替わってしまう
                    // (保存→再オープンで Mac → Windows に化け、非互換文字で保存不可になる)。
                    // 標準 xattr は EncodingDetector の判定で最優先の確定材料になるため、
                    // これを書くことでラウンドトリップでエンコーディングが保持される。
                    // RTF/RTFD はエンコーディング情報を本体に持つため対象外。
                    // 整形した Markdown も、書類のエンコーディングで書くので同じ。
                    if self.documentType == .plain || self.isMarkdownDocument {
                        EncodingDetector.shared.writeTextEncodingToExtendedAttribute(self.documentEncoding, to: xattrURL)
                    }
                }
                // ユーザ操作の保存 (Save / Save As) が成功したらフラグを立てる。
                // 以降の Save As の保存ダイアログでは内容ヘッド提案ではなく既存
                // ファイル名が出るようにするため。autosave (= autosaveInPlaceOperation
                // 等) ではフラグを変えない (ユーザはまだ保存していない扱い)。
                if saveOperation == .saveOperation || saveOperation == .saveAsOperation {
                    self.hasBeenUserSaved = true
                    // Markdown のソースを .txt などで別に保存したら、普通のプレーンテキストになる
                    if self.isUnlockedMarkdownSource && !self.isMarkdownSource {
                        self.isUnlockedMarkdownSource = false
                        NotificationCenter.default.post(name: Document.documentTypeDidChangeNotification, object: self)
                    }
                    // AppKit 内部の noteNewRecentDocumentURL 呼び出しに頼ると、
                    // autosavesInPlace + 新規 untitled 書類 + 保存直後の close で
                    // Open Recent に登録されない症状が出る (macOS 15 で再現)。
                    // 防御的に保存完了時点で明示的に登録する。
                    // autosaveInPlace 系では発火させない (まだユーザが saveAs
                    // していない一時状態の URL を recents に入れたくないため)。
                    if let savedURL = self.fileURL {
                        NSDocumentController.shared.noteNewRecentDocumentURL(savedURL)
                    }
                }
                // 縦書きの連続モードで Cmd+S 直後に textView の右半分が白紙になる
                // 不具合の対応。保存処理 (data(ofType:) → .textLayoutSections の処理)
                // で textContainer サイズが暗黙的に変化するが、縦書き時は
                // ScalingScrollView の自動調整が無効化されているため
                // frameDidChange 経由の再計算がかからない。
                // 同期で呼ぶと AppKit のレイアウトパスがまだ走っていないため効かない。
                // 次の runloop に遅延させて、layoutManager を強制的に
                // 再レイアウトしてから textView frame を再計算する。
                DispatchQueue.main.async { [weak self] in
                    guard let self = self,
                          let wc = self.windowControllers.first as? EditorWindowController else { return }
                    wc.refreshTextViewLayoutAfterSave()
                }
            } else {
                // 保存失敗時は untitledDocumentName を復元
                if saveOperation == .saveOperation || saveOperation == .saveAsOperation {
                    if self.untitledDocumentName == nil {
                        self.untitledDocumentName = savedUntitledName
                    }
                }
            }

            // Save Panel の参照をクリーンアップ
            self.savePanelFormatTag = nil
            self.savePanelEncodingPopUp = nil
            self.savePanelLineEndingPopUp = nil
            self.savePanelBOMCheckbox = nil
            self.saveFormatAction = nil
            self.saveEncodingAction = nil

            // Save Panel でのフォーマット選択の後始末。
            // 保存成功時はパネルの選択を書類に採用し、ファイルと書類状態を一致させる。
            // (以前は常に元の状態へ復元していたため、fileURL は新しいファイルを指すのに
            //  書類タイプ・エンコーディング表示が保存前のまま残る不整合があった)
            // 保存失敗時のみ元の状態へ復元する。
            if formatChanged {
                if effectiveError == nil {
                    let wasPlain = originalDocumentType == .plain
                    let isPlainNow = self.documentType == .plain
                    if wasPlain != isPlainNow {
                        // プレーン ↔ リッチが変わる保存は、テキスト属性や textView の
                        // isRichText 等の変換も必要になるため、保存したファイルを
                        // 読み直して再オープンと同じ状態にそろえる。
                        // 保存パイプラインが完全に終わってから行うため次の runloop に遅延する。
                        let savedURL = self.fileURL
                        let savedFileType = self.fileType
                        DispatchQueue.main.async { [weak self] in
                            guard let self = self,
                                  let url = savedURL, let type = savedFileType else { return }
                            do {
                                self.isPerformingInternalRevert = true
                                defer { self.isPerformingInternalRevert = false }
                                try self.revert(toContentsOf: url, ofType: type)
                                // read 経路は textView の isRichText 等を再構成しないため、
                                // ウィンドウ側のビュー状態を書類タイプに合わせて更新する
                                if let wc = self.windowControllers.first as? EditorWindowController {
                                    wc.updateForRichTextState(self.documentType != .plain)
                                    wc.setupTextViews(with: self.textStorage)
                                }
                            } catch {
                                // 読み直せない場合は書類状態の採用のみ反映する
                                NotificationCenter.default.post(name: Document.documentTypeDidChangeNotification, object: self)
                            }
                        }
                    } else {
                        // 同クラス内の変更 (エンコーディング・改行・BOM、RTF↔RTFD、
                        // Word/Markdown 形式) はそのまま採用し、ツールバー等の表示を更新する
                        NotificationCenter.default.post(name: Document.documentTypeDidChangeNotification, object: self)
                    }
                } else {
                    self.documentType = originalDocumentType
                    self.isMarkdownDocument = originalIsMarkdownDocument
                    self.documentEncoding = originalEncoding
                    self.lineEnding = originalLineEnding
                    self.hasBOM = originalHasBOM
                    self.fileType = originalFileType
                }
            }

            completionHandler(effectiveError)
        }
    }

    /// Word/ODT 系の typeName をエクスポートフォーマットタグに変換する
    /// (該当しない typeName は nil)
    private nonisolated static func wordExportFormatTag(forTypeName typeName: String) -> Int? {
        switch typeName {
        case "com.microsoft.word.doc": return 3
        case "com.microsoft.word.wordml": return 4
        case "org.openxmlformats.wordprocessingml.document": return 5
        case "org.oasis-open.opendocument.text": return 6
        default: return nil
        }
    }

    /// Markdown ドキュメントの場合は Markdown 形式でファイルに書き込む
    /// NSDocument の保存チェーンの中で最終的にファイルに書き込むメソッド。
    /// ここで RTF の代わりに Markdown を書き込むことで、
    /// NSDocument の内部状態（textStorage等）を壊さずにファイルだけ Markdown にできる。
    override nonisolated func write(to url: URL, ofType typeName: String, for saveOperation: NSDocument.SaveOperationType, originalContentsURL absoluteOriginalContentsURL: URL?) throws {
        let isMarkdown = MainActor.assumeIsolated { self.isMarkdownDocument }
        if isMarkdown,
           saveOperation == .saveOperation
            || saveOperation == .saveAsOperation
            || saveOperation == .autosaveInPlaceOperation
            || saveOperation == .autosaveElsewhereOperation {
            // 開いたときのエンコーディング・BOM のまま書く
            let markdownData = try MainActor.assumeIsolated {
                try self.encodedDataForSaving(self.markdownTextToSave(to: url))
            }
            try markdownData.write(to: url, options: .atomic)
            return
        }

        // Word/ODT 形式で保存する場合は generateExportData() でファイルに書き込む。
        // typeName で判定することで、Save As でパネルから選ばれた直後だけでなく、
        // 保存後に fileType が Word 系のまま編集を続けた場合の上書き保存・autosave も
        // この経路を通る (これがないと通常経路に落ちて data(ofType:) が documentType
        // に従った RTF データを .docx 等へ書き込み、ファイルが壊れる)。
        if let tag = Self.wordExportFormatTag(forTypeName: typeName) {
            let data = try MainActor.assumeIsolated {
                try self.generateExportData(
                    formatTag: tag,
                    selectionOnly: false,
                    encodingPopUp: nil,
                    lineEndingPopUp: nil,
                    bomCheckbox: nil
                )
            }
            try data.write(to: url, options: .atomic)
            return
        }

        // フォールバック: Save Panel で Word/ODT フォーマット（tag 3-6）が選択されたのに
        // typeName が Word 系で渡ってこなかった場合に備える。
        // パネル経由の保存は常に .saveAsOperation (名称未設定書類の初回保存を含む)。
        // .saveOperation を含めると、パネルをキャンセルして残留したタグで上書き保存時に
        // Word データが元ファイルへ書き込まれる事故経路になるため限定する。
        let formatTag = MainActor.assumeIsolated { self.savePanelFormatTag }
        if let tag = formatTag,
           saveOperation == .saveAsOperation,
           [3, 4, 5, 6].contains(tag) {
            let data = try MainActor.assumeIsolated {
                try self.generateExportData(
                    formatTag: tag,
                    selectionOnly: false,
                    encodingPopUp: nil,
                    lineEndingPopUp: nil,
                    bomCheckbox: nil
                )
            }
            try data.write(to: url, options: .atomic)
            return
        }

        try super.write(to: url, ofType: typeName, for: saveOperation, originalContentsURL: absoluteOriginalContentsURL)
    }

    /// 上書き保存時に AppKit の安全保存 (writeSafely の既定実装) を回避し、
    /// 直接アトミック書き込みを行う。
    ///
    /// 安全保存は内部で「元ファイルを一時ディレクトリ (NSIRD_*) へリンク/クローン
    /// する操作」を行うが、App Store / TestFlight 署名版を一部の環境で実行すると
    /// この操作が sandbox に forbidden-link-priv で拒否される。その結果、リッチ
    /// テキスト書類の 2 回目以降の上書き保存が NSFileWriteNoPermissionError (513)
    /// で失敗し、中断された安全保存が元ファイルを <名前>.sb-XXXX に退避リネーム
    /// したまま放置したり、終了時の自動保存が暗黙キャンセルされて入力が失われたり
    /// する (いずれもアプリのコードは関与しない OS 側の挙動。プレーンテキストや
    /// TextEdit はこの操作を伴わないため影響を受けない)。
    ///
    /// 対策として、上書き保存 (.saveOperation / .autosaveInPlaceOperation) では
    /// 最初から安全保存を使わず、data(ofType:) の結果を Data.write(options:.atomic)
    /// で直接書き込む (write(to:) 経由)。アトミック書き込みは同一ディレクトリ内の
    /// 一時ファイル → rename(2) で行われ、拒否されるリンク/クローン操作を一切
    /// 伴わない (Markdown 保存で実績のある経路)。これにより退避リネームもデータ
    /// 損失も根本から防ぐ。新規保存 (.saveAsOperation 等) は保存パネル由来の
    /// セキュリティスコープ確立を安全保存に委ねる必要があるため super を使う。
    /// RTFD はパッケージのためアトミック直接書き込みできず super を使う。
    override nonisolated func writeSafely(to url: URL, ofType typeName: String, for saveOperation: NSDocument.SaveOperationType) throws {
        let isPackage = typeName == "com.apple.rtfd"
            || MainActor.assumeIsolated { self.documentType == .rtfd }
        let isOverwrite = saveOperation == .saveOperation
            || saveOperation == .autosaveInPlaceOperation
        // RTF から変換した RTFD は sandbox の「関連ファイル」経由でアクセスしている。
        // この場合は同じフォルダに一時ファイル／一時フォルダを作れないため、AppKit の
        // 安全保存 (元ファイルの退避・バージョン保全を伴う) が必ず失敗する。
        // FileWrapper のアトミック書き込み (write(to:) 経由) は許可されるので、
        // パッケージでも安全保存を経由せず直接書き込む。
        let usesRelatedItemAccess = MainActor.assumeIsolated { self.usesRelatedItemAccessForSaving }
        // 直接書き込むと、上書きされる外の変更を AppKit がバージョンに残さないので、先に残す。
        // 安全保存でも、AppKit がたずねた「このまま保存」のときにしか残さない。
        if isOverwrite, !isPackage || usesRelatedItemAccess || MainActor.assumeIsolated({ self.isKeepingOwnChanges }) {
            try preserveExternalChangeBeforeOverwriting(at: url)
            preserveOriginalBeforeFirstOverwrite(at: url)
        }
        if isOverwrite { savedEditsLock.withLock { $0.willOverwrite(url) } }
        guard isOverwrite, !isPackage || usesRelatedItemAccess else {
            try super.writeSafely(to: url, ofType: typeName, for: saveOperation)
            noteDocumentWritten(for: saveOperation)
            // 書類ファイルそのものへの保存なら、外部変更の照合材料として内容を記録する
            // (autosaveElsewhere は自動保存先への書き込みなので対象外)
            if saveOperation != .autosaveElsewhereOperation {
                recordDiskContentSnapshot(of: url, reason: "writeSafely(super)")
                savedEditsLock.withLock { $0.didSave(url) }
            }
            return
        }
        if isPackage {
            try writeRTFDPackageAtomically(to: url, ofType: typeName)
        } else {
            try self.write(to: url, ofType: typeName, for: saveOperation, originalContentsURL: nil)
        }
        // 安全保存を経由していないため、NSDocument が通常 writeSafely 内で記録する
        // ファイル更新日時を自前で更新する (次回保存時の競合検出に使われる)。
        if let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
           let modDate = attrs[.modificationDate] as? Date {
            MainActor.assumeIsolated { self.fileModificationDate = modDate }
        }
        // 外部変更の照合材料として、いま書いた内容を記録する。協調書き込みの内側
        // (= 他のプレゼンタへ変更が通知される前) で記録するので取りこぼさない。
        recordDiskContentSnapshot(of: url, reason: "writeSafely(direct)")
        savedEditsLock.withLock { $0.didSave(url) }
        noteDocumentWritten(for: saveOperation)
        // ここで .sb-* を掃除してはいけない。
        //
        // NSDocument のバージョン保全 (NSFileVersion) は writeSafely から戻ったあとに
        // AppKit が行い、その材料として書類と同じフォルダの `<名前>.sb-XXXX` を使う。
        // 以前ここで掃除していたため、AppKit が使う前の現役の一時ファイルを消してしまい、
        // 「NSFileVersion tried to add a new generation and failed ... No such file or
        // directory」で版の作成に失敗し続けていた (= バージョンをブラウズしても履歴が
        // 出ない)。
        //
        // 掃除の呼び出しは事後リカバリ方式だった頃の名残で、当時は 513 で失敗して救済した
        // ときにだけ走る例外処理だった。先手方式に変えて writeSafely を常にバイパスする
        // ようになった結果、通常の保存でも毎回走るようになっていた。
        // 先手方式では安全保存を経由しないので、この経路で残骸が生じることはない。
        // 救済経路 (save 完了時 / close 時) の掃除はそのまま残してある。
    }

    /// RTFD パッケージを安全保存を経由せずアトミックに書き込む。
    ///
    /// NSDocument の既定の write(to:...) は FileWrapper を options なしで書くため、
    /// 既存のパッケージがある場所へ書くと NSFileWriteFileExistsError (516) になる
    /// (通常は安全保存が新しい一時パスへ書いてから差し替えるので問題にならない)。
    /// 安全保存を使えない関連ファイル経由の RTFD では、ここで .atomic を指定して
    /// 既存パッケージを差し替える。
    nonisolated func writeRTFDPackageAtomically(to url: URL, ofType typeName: String) throws {
        let wrapper = try MainActor.assumeIsolated {
            try self.fileWrapper(ofType: typeName)
        }
        try wrapper.write(to: url, options: .atomic, originalContentsURL: nil)
    }

    /// 中断された安全保存が書類と同じフォルダに残す一時ファイル
    /// (`<ファイル名>.sb-XXXXXXXX-XXXXXX`) を削除する。
    /// sandbox の制限で削除できない場合もあるため、失敗は無視する。
    private nonisolated static func cleanupSafeSaveLeftovers(for url: URL) {
        let dir = url.deletingLastPathComponent()
        let prefix = url.lastPathComponent + ".sb-"
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: dir.path) else { return }
        for name in names where name.hasPrefix(prefix) {
            let leftover = dir.appendingPathComponent(name)
            if (try? FileManager.default.removeItem(at: leftover)) != nil {
                Logger(subsystem: "jp.co.artman21.Jedit", category: "save")
                    .error("removed leftover safe-save temp: \(leftover.path, privacy: .public)")
            }
        }
    }

    /// 現在のウィンドウ状態でプリセットデータを更新
    func updatePresetDataFromCurrentState() {
        guard presetData != nil else { return }

        // ドキュメントタイプに基づいてフォーマット情報を同期
        switch documentType {
        case .plain:
            presetData?.format.richText = false
            presetData?.format.textEncoding = documentEncoding.rawValue
            presetData?.format.bom = hasBOM
            switch lineEnding {
            case .lf:
                presetData?.format.lineEndingType = .lf
            case .cr:
                presetData?.format.lineEndingType = .cr
            case .crlf:
                presetData?.format.lineEndingType = .crlf
            }
        case .rtf, .rtfd:
            presetData?.format.richText = true
        default:
            presetData?.format.richText = true
        }

        // 最初のウィンドウコントローラからウィンドウ情報を取得
        guard let windowController = windowControllers.first as? EditorWindowController,
              let window = windowController.window else { return }

        // ウィンドウのフレームを取得
        let frame = window.frame

        // プリセットデータを更新
        presetData?.view.windowX = frame.origin.x
        presetData?.view.windowY = frame.origin.y
        presetData?.view.windowWidth = frame.size.width
        presetData?.view.windowHeight = frame.size.height

        // ツールバー displayMode を保存
        if let toolbar = window.toolbar {
            presetData?.view.toolbarDisplayMode = Int(toolbar.displayMode.rawValue)
        }

        // printInfo を presetData に保存
        presetData?.printInfo = NewDocData.PrintInfoData(from: self.printInfo)

        // pageLayout のマージン・スケールを self.printInfo から同期する。
        // システム標準の Page Setup ダイアログで変更された場合、self.printInfo にしか反映
        // されず、保存時に使われる presetData?.pageLayout がデフォルト値のまま保存されて
        // しまうため（再オープンでレイアウトがデフォルトに戻る原因）、ここで同期する。
        presetData?.pageLayout.topMarginPoints = self.printInfo.topMargin
        presetData?.pageLayout.leftMarginPoints = self.printInfo.leftMargin
        presetData?.pageLayout.rightMarginPoints = self.printInfo.rightMargin
        presetData?.pageLayout.bottomMarginPoints = self.printInfo.bottomMargin
        presetData?.pageLayout.printScale = self.printInfo.scalingFactor

        // ブックマークツリーを presetData に保存
        serializeBookmarksToPresetData()
    }

    /// プリセットデータを拡張属性に書き込む
    private func writePresetDataToExtendedAttribute(at url: URL) {
        guard let presetData = self.presetData else { return }

        do {
            let encoder = JSONEncoder()
            encoder.outputFormatting = .prettyPrinted
            let data = try encoder.encode(presetData)

            // 拡張属性に書き込む
            let result = data.withUnsafeBytes { (bytes: UnsafeRawBufferPointer) -> Int32 in
                return setxattr(
                    url.path,
                    Document.presetDataExtendedAttributeKey,
                    bytes.baseAddress,
                    data.count,
                    0,
                    0
                )
            }

            if result != 0 {
                Swift.print("Failed to write preset data to extended attribute: \(errno)")
            }
        } catch {
            Swift.print("Failed to encode preset data: \(error)")
        }
    }

    /// 修正日付を保持したままプリセットデータを拡張属性に書き込む（外部から呼び出し可能）
    /// Finder ロックファイルの場合は書き込みをスキップする
    func savePresetDataToExtendedAttribute(at url: URL) {
        guard let presetData = self.presetData else { return }

        // 現在のファイル属性を取得（ロック状態）
        let isLocked: Bool
        do {
            let attrs = try FileManager.default.attributesOfItem(atPath: url.path)
            isLocked = (attrs[.immutable] as? Bool) ?? false
        } catch {
            isLocked = false
        }

        // Finder ロック (immutable) は「編集データ (本文)」を保護するためのもので、
        // 編集形式 (presetData = ウィンドウ位置・カーソル位置・表示設定等) まで
        // 凍結する意図ではない。presetData は常に最新へ更新する。
        // ただし immutable フラグは setxattr も拒否するため、ロック中は一時的に
        // フラグを外して書き込み、終了後に必ず戻す。
        // (かつてはロック中スキップだったため、ロックした書類を閉じても位置が
        //  保存されず、次に開くと古い位置が復元される症状が出ていた)
        if isLocked {
            do {
                try FileManager.default.setAttributes([.immutable: false], ofItemAtPath: url.path)
            } catch {
                Logger(subsystem: "jp.co.artman21.Jedit", category: "position")
                    .error("presetData xattr write skipped: cannot lift immutable flag for \(url.lastPathComponent, privacy: .public): \(String(describing: error), privacy: .public)")
                return
            }
        }
        defer {
            if isLocked {
                try? FileManager.default.setAttributes([.immutable: true], ofItemAtPath: url.path)
            }
        }

        // stat で元のアクセス日時・修正日時を取得
        var originalStat = stat()
        let statResult = stat(url.path, &originalStat)

        do {
            let encoder = JSONEncoder()
            encoder.outputFormatting = .prettyPrinted
            let data = try encoder.encode(presetData)

            // 拡張属性に書き込む
            let result = data.withUnsafeBytes { (bytes: UnsafeRawBufferPointer) -> Int32 in
                return setxattr(
                    url.path,
                    Document.presetDataExtendedAttributeKey,
                    bytes.baseAddress,
                    data.count,
                    0,
                    0
                )
            }

            if result != 0 {
                // 診断も兼ねて unified log に出す (log show で回収可能)
                Logger(subsystem: "jp.co.artman21.Jedit", category: "position")
                    .error("presetData xattr write failed for \(url.lastPathComponent, privacy: .public): errno=\(errno)")
            } else {
                // 拡張属性の書き込み成功後、修正日付を元に戻す
                if statResult == 0 {
                    var times = [timespec](repeating: timespec(), count: 2)
                    times[0] = originalStat.st_atimespec  // アクセス日時
                    times[1] = originalStat.st_mtimespec  // 修正日時
                    utimensat(AT_FDCWD, url.path, &times, 0)
                }
                // フラグをリセット
                presetDataEdited = false
            }
        } catch {
            Swift.print("Failed to encode preset data: \(error)")
        }
    }

    /// 拡張属性からプリセットデータのJSONデータを読み込む（nonisolated）
    private nonisolated static func readPresetDataRaw(at url: URL) -> Data? {
        let key = "jp.co.artman21.jedit.presetData"
        // 拡張属性のサイズを取得
        let size = getxattr(url.path, key, nil, 0, 0, 0)
        guard size > 0 else { return nil }

        // データを読み込む
        var data = Data(count: size)
        let result = data.withUnsafeMutableBytes { (bytes: UnsafeMutableRawBufferPointer) -> ssize_t in
            return getxattr(
                url.path,
                key,
                bytes.baseAddress,
                size,
                0,
                0
            )
        }

        guard result > 0 else { return nil }
        return data
    }

    /// 拡張属性からプリセットデータをデコードする（MainActor）
    private static func decodePresetData(from data: Data) -> NewDocData? {
        do {
            let decoder = JSONDecoder()
            let presetData = try decoder.decode(NewDocData.self, from: data)
            return presetData
        } catch {
            Swift.print("Failed to decode preset data from extended attribute: \(error)")
            return nil
        }
    }

    /// ファイル読み込み後にプリセットデータを拡張属性から読み込んで適用
    override nonisolated func read(from url: URL, ofType typeName: String) throws {
        MainActor.assumeIsolated { self.markdownSourceAwaitingRender = nil }
        // init() で入った新規書類用のプリセットの UTI は、ファイルから読む書類には当てはまらない
        newDocumentPresetUTI = nil

        // テキストクリッピングファイルの場合は専用の処理
        if typeName == "com.apple.finder.textclipping" {
            try readTextClipping(from: url)
            return
        }

        // Word / OpenDocument ファイルの場合は新規リッチテキスト書類として読み込む
        let wordODTTypes = [
            "com.microsoft.word.doc",
            "org.openxmlformats.wordprocessingml.document",
            "com.microsoft.word.wordml",
            "org.oasis-open.opendocument.text"
        ]
        if wordODTTypes.contains(typeName) {
            try readWordOrODTDocument(from: url, ofType: typeName)
            return
        }

        // .xml ファイルが Word 2003 XML (WordML) かどうかを内容で判定
        if typeName == "public.xml" || url.pathExtension.lowercased() == "xml" {
            if Self.isWordMLFile(url: url) {
                try readWordOrODTDocument(from: url, ofType: "com.microsoft.word.wordml")
                return
            }
        }

        // Markdown ファイルの場合
        if Self.isMarkdownType(typeName) || Self.isMarkdownFile(url: url) {
            if !UserDefaults.standard.bool(forKey: "openMarkdownAsPlainText"), !isReloadingMarkdownSource {
                // 拡張子が .md でも実際の内容が RTF の場合はMarkdownとして扱わない
                if Self.isActuallyRTF(url: url) {
                    // RTFとして通常フローで読み込む
                } else {
                    try readMarkdownDocument(from: url)
                    recordDiskContentSnapshotInBackground(of: url, reason: "read")
                    hasUnpreservedOriginalLock.withLock { $0 = true }
                    savedEditsLock.withLock { $0.removeAll() }
                    // Markdown 書類でも presetData (ツールバー項目識別子等) を
                    // xattr から復元する。readMarkdownDocument 内で設定した
                    // Markdown 用デフォルト (preventEditing, lineHeightMultiple)
                    // は xattr 由来の値で上書きしつつ、欠落していれば再設定する。
                    if let jsonData = Document.readPresetDataRaw(at: url) {
                        MainActor.assumeIsolated {
                            if let loadedPresetData = Document.decodePresetData(from: jsonData) {
                                self.presetData = loadedPresetData
                                // Markdown 固有の固定設定を保証
                                self.presetData?.view.preventEditing = true
                                if self.presetData?.format.lineHeightMultiple == 0 {
                                    self.presetData?.format.lineHeightMultiple = 1.8
                                }
                                self.applyPrintInfoFromPresetData()
                            }
                        }
                    }
                    return
                }
            }
            // プレーンテキストとして読み込む場合は通常のフローへ
        }

        // 本文の読み込みから基本フォントの適用までを 1 回の編集にまとめる (Jedit Ω と同じ)。
        // まとめないと、本文を入れた時点で読み込み前のフォントのままフォント代替
        // (fixAttributes) が全文に走り、和文・記号のたびにランが分かれる
        // (5MB の TSV で 84 万ラン・数秒)。まとめれば代替は endEditing で 1 回だけ、
        // それも基本フォントの上で走るのでほとんど分かれない。
        // 書類を開くとき (レイアウトマネージャ未接続) だけに限る。復帰 (revert) 中は
        // ウィンドウ側が読み込み途中の通知でレイアウトに触れうるため従来どおりにする。
        let batchesLoadEditing = MainActor.assumeIsolated {
            guard self.textStorage.layoutManagers.isEmpty else { return false }
            self.textStorage.beginEditing()
            return true
        }
        var loadEditingEnded = false
        func endLoadEditing() {
            guard batchesLoadEditing, !loadEditingEnded else { return }
            loadEditingEnded = true
            MainActor.assumeIsolated {
                self.textStorage.endEditing()
            }
        }
        defer { endLoadEditing() }

        // まず通常のファイル読み込みを行う
        // RTFD パッケージでシンボリックリンクがサンドボックス外を指す場合に
        // FileWrapper の作成が失敗することがあるため、フォールバックで再試行する
        let isRTFDType = typeName == "com.apple.rtfd" || url.pathExtension.lowercased() == "rtfd"
        if isRTFDType {
            do {
                try super.read(from: url, ofType: typeName)
            } catch {
                // アクセスできないシンボリックリンクをスキップして FileWrapper を作成し再試行
                let fileWrapper = try Self.createRTFDFileWrapperSkippingInaccessibleSymlinks(from: url)
                try read(from: fileWrapper, ofType: "com.apple.rtfd")
            }
        } else {
            try super.read(from: url, ofType: typeName)
        }

        // 拡張属性からプリセットデータのJSONを読み込む
        if let jsonData = Document.readPresetDataRaw(at: url) {
            MainActor.assumeIsolated {
                // MainActorでデコードして適用
                if let loadedPresetData = Document.decodePresetData(from: jsonData) {
                    self.presetData = loadedPresetData
                    // Note: プリセットデータのdocumentType設定は読み込んだファイルのタイプを優先する
                    // （ファイル自体のフォーマットが正）

                    // printInfo を復元
                    self.applyPrintInfoFromPresetData()
                }
                // プレーンテキストの場合はBasic Fontを適用
                self.applyBasicFontIfPlainText()

                // RTF/RTFDファイルから読み込んだ document attributes の properties を適用
                // （拡張属性よりも RTF document attributes の properties を優先）
                self.applyLoadedDocumentAttributeProperties()
                // ビュー・ページ設定も Document Attributes から適用（presetData より優先。
                // ただしウィンドウサイズ・ズームは xattr の方が新しいためスキップする）
                self.applyLoadedDocumentAttributeViewSettings(presetDataFromXattr: true)

                // ブックマーク復元は read の終端（ルビ・傍点パースの後）で行う
            }
        } else if let omegaPresetData = JeditOmegaSettingImporter.importSettings(from: url) {
            // JeditΩ の拡張属性が見つかった場合
            MainActor.assumeIsolated {
                self.presetData = omegaPresetData
                // JeditΩ の印刷設定（orientation, margins, scale）を document の printInfo に直接適用
                // paperSize は document の元の値を維持する
                JeditOmegaSettingImporter.applyPrintSettings(from: url, to: self.printInfo)
                // プレーンテキストの場合はBasic Fontを適用
                self.applyBasicFontIfPlainText()
            }
        } else {
            // 拡張属性がない場合は、書類タイプテーブルからマッチングし、
            // マッチしなければファイルタイプに応じたデフォルトのNewDocDataを設定
            MainActor.assumeIsolated {
                self.presetData = self.createDefaultPresetDataForCurrentDocumentType(url: url, typeName: typeName)
                // プレーンテキストの場合はBasic Fontを適用
                self.applyBasicFontIfPlainText()

                // RTF/RTFDファイルから読み込んだ document attributes の properties を適用
                self.applyLoadedDocumentAttributeProperties()
                // ビュー・ページ設定も Document Attributes から適用（presetData より優先）
                self.applyLoadedDocumentAttributeViewSettings()

                // ブックマーク復元は read の終端（ルビ・傍点パースの後）で行う
            }
        }

        // 基本フォントまで適用したのでここで編集を閉じ、フォント代替を 1 回だけ走らせる
        endLoadEditing()
        // 復帰 (revert) など読み込みを括れなかった場合は、ウィンドウ側の当て直しを省かない
        if !batchesLoadEditing {
            MainActor.assumeIsolated { self.loadedBasicFont = nil }
        }

        // 外部変更の照合材料として、読み込んだファイルの内容を記録する
        // (開いた直後にクラウド同期が更新日時だけを変えた場合の読み直しを防ぐ)。
        // 大きなファイルで開く処理を遅らせないよう、ハッシュ計算は裏で行う。
        if !url.lastPathComponent.hasPrefix("JeditShare-") {
            recordDiskContentSnapshotInBackground(of: url, reason: "read")
            hasUnpreservedOriginalLock.withLock { $0 = true }
            savedEditsLock.withLock { $0.removeAll() }
        }

        // Share Extension からの一時ファイルは新規書類として扱う
        if url.lastPathComponent.hasPrefix("JeditShare-") {
            MainActor.assumeIsolated {
                self.fileURL = nil
                // Share Extension 由来は新規書類扱い (= まだユーザ保存していない)。
                self.hasBeenUserSaved = false
            }
            try? FileManager.default.removeItem(at: url)
        } else {
            // 通常のファイルオープン: 既存ファイルから読み込んだので、
            // 「ユーザが意識して扱っているファイル」として扱う。
            // 保存ダイアログで内容ヘッドが提案されるのは新規書類だけにしたい。
            MainActor.assumeIsolated {
                self.hasBeenUserSaved = true
            }
        }

        #if JEDIT_PRO
        // 青空文庫記法のルビ (`漢字《かんじ》` / `|親文字《ルビ》`) と傍点
        // (`青空［＃「青空」に傍点］` 等) をパースして属性に変換する。
        // Markdown/インポート書類はスキップ。
        // 既定 OFF。ON にするとプレーンテキスト/RTF の《》がルビ解釈されるため、
        // 引用記号として使うユーザーの誤動作を防ぐためユーザー設定でガード。
        // 順序: ルビ → 傍点 (ルビ記法が消えると傍点の後方参照の隣接判定が成立する)
        MainActor.assumeIsolated {
            guard AozoraRubyParser.isParsingEnabled else { return }
            guard !self.isMarkdownDocument, !self.isImportedDocument else { return }
            switch self.documentType {
            case .plain, .rtf, .rtfd:
                AozoraRubyParser.applyAnnotations(to: self.textStorage)
                AozoraBoutenParser.applyAnnotations(to: self.textStorage)
            default:
                break
            }
        }
        #endif

        // ブックマーク復元。
        // 重要: ルビ・傍点パース（記法文字の除去）より後に行うこと。
        // presetData のブックマーク range は編集中 textStorage（記法除去後）の
        // 座標系で保存されているため、除去前の生テキストに適用すると、
        // ブックマークより前にあるルビ記法の文字数ぶん位置がずれる。
        MainActor.assumeIsolated {
            if !self.restoreBookmarksFromPresetData() {
                // presetData にブックマークがない場合、
                // RTF/RTFD ならリンク属性から復元を試みる
                if self.documentType == .rtf || self.documentType == .rtfd {
                    self.restoreBookmarksFromLinkAttributes()
                }
            }
        }
    }

    // MARK: - Word / OpenDocument Support
    // → Moved to Document+FileIO.swift

    // MARK: - Markdown Support
    // → Moved to Document+FileIO.swift

    // MARK: - Text Clipping Support
    // → Moved to Document+FileIO.swift

    // MARK: - Properties Panel

    /// プロパティパネル（ドキュメントごとに1つ）
    private var propertyPanel: PropertyPanel?

    /// プロパティパネルを表示
    @IBAction func showProperties(_ sender: Any?) {
        if propertyPanel == nil {
            propertyPanel = PropertyPanel.loadFromNib()
        }
        propertyPanel?.showPanel(for: self)
    }

    // MARK: - Menu Validation

    /// ブックマーク機能をサポートしない書類かどうか（Markdown, Word/ODT）
    var isBookmarkUnsupported: Bool {
        return isMarkdownDocument || isImportedDocument
    }

    override func validateUserInterfaceItem(_ item: NSValidatedUserInterfaceItem) -> Bool {
        if item.action == #selector(showProperties(_:)) {
            // 書類ウィンドウがある場合のみ有効
            return windowControllers.first?.window != nil
        }
        // ブックマーク関連メニューは md/Word/ODT では無効
        if item.action == #selector(bookmarkSelection(_:)) ||
           item.action == #selector(showBookmarkPanel(_:)) {
            return !isBookmarkUnsupported
        }

        let result = super.validateUserInterfaceItem(item)

        // Shift+Cmd+S の動作を設定に応じて切り替え（タイトルを入れ替える）
        let useSaveAs = UserDefaults.standard.bool(forKey: UserDefaults.Keys.useSaveAs)
        if let menuItem = item as? NSMenuItem {
            if menuItem.action == #selector(NSDocument.duplicate(_:)) {
                menuItem.title = useSaveAs
                    ? NSLocalizedString("Save As…", comment: "File menu: Save As")
                    : NSLocalizedString("Duplicate", comment: "File menu: Duplicate")
            } else if menuItem.action == #selector(NSDocument.saveAs(_:)) {
                menuItem.title = useSaveAs
                    ? NSLocalizedString("Duplicate", comment: "File menu: Duplicate")
                    : NSLocalizedString("Save As…", comment: "File menu: Save As")
            }
        }

        return result
    }

    // MARK: - Save As / Duplicate 切り替え

    /// Shift+Cmd+S (Duplicate) のアクションを設定に応じてリダイレクト
    @IBAction override func duplicate(_ sender: Any?) {
        if UserDefaults.standard.bool(forKey: UserDefaults.Keys.useSaveAs) {
            // Save As モード: Save As を実行
            super.saveAs(sender)
        } else {
            super.duplicate(sender)
        }
    }

    /// Option+Shift+Cmd+S (Save As) のアクションを設定に応じてリダイレクト
    @IBAction override func saveAs(_ sender: Any?) {
        if UserDefaults.standard.bool(forKey: UserDefaults.Keys.useSaveAs) {
            // Save As モード: Option 時は Duplicate を実行
            super.duplicate(sender)
        } else {
            super.saveAs(sender)
        }
    }

    // MARK: - Page Setup

    override func runPageLayout(_ sender: Any?) {
        #if DEBUG
        Swift.print("=== runPageLayout called ===")
        Swift.print("Before: paperSize=\(self.printInfo.paperSize), orientation=\(self.printInfo.orientation.rawValue), scale=\(self.printInfo.scalingFactor)")
        #endif

        // NSPageLayout を作成してモーダルで表示
        let pageLayout = NSPageLayout()

        // ウィンドウがあればシートとして表示、なければモーダルダイアログ
        if let window = self.windowControllers.first?.window {
            pageLayout.beginSheet(with: self.printInfo, modalFor: window, delegate: self, didEnd: #selector(pageLayoutDidEnd(_:returnCode:contextInfo:)), contextInfo: nil)
        } else {
            let result = pageLayout.runModal(with: self.printInfo)
            pageLayoutDidEnd(pageLayout, returnCode: result, contextInfo: nil)
        }
    }

    @objc private func pageLayoutDidEnd(_ pageLayout: NSPageLayout, returnCode: Int, contextInfo: UnsafeMutableRawPointer?) {
        #if DEBUG
        Swift.print("=== pageLayoutDidEnd called ===")
        Swift.print("returnCode: \(returnCode) (OK=1, Cancel=0)")
        Swift.print("After: paperSize=\(self.printInfo.paperSize), orientation=\(self.printInfo.orientation.rawValue)")
        Swift.print("topMargin=\(self.printInfo.topMargin), bottomMargin=\(self.printInfo.bottomMargin)")
        Swift.print("leftMargin=\(self.printInfo.leftMargin), rightMargin=\(self.printInfo.rightMargin)")
        Swift.print("scalingFactor=\(self.printInfo.scalingFactor)")
        #endif

        // OKボタンが押された場合のみ通知
        if returnCode == NSApplication.ModalResponse.OK.rawValue {
            // presetData の printInfo も更新
            presetData?.printInfo = NewDocData.PrintInfoData(from: self.printInfo)
            presetDataEdited = true

            NotificationCenter.default.post(name: Document.printInfoDidChangeNotification, object: self)
        }
    }

    // MARK: - Printing

    override func printOperation(withSettings printSettings: [NSPrintInfo.AttributeKey: Any]) throws -> NSPrintOperation {
        // EditorWindowControllerから印刷設定を取得
        guard let windowController = windowControllers.first as? EditorWindowController,
              let config = windowController.printPageViewConfiguration() else {
            throw NSError(domain: NSCocoaErrorDomain, code: NSFileNoSuchFileError, userInfo: [
                NSLocalizedDescriptionKey: "Cannot print: No text view available".localized
            ])
        }

        // 印刷情報を取得
        let printInfo = self.printInfo.copy() as! NSPrintInfo

        // 印刷設定を適用
        for (key, value) in printSettings {
            printInfo.dictionary()[key] = value
        }

        // 印刷パネルアクセサリコントローラを作成
        let accessoryController = PrintPanelAccessoryController(
            nibName: "PrintPanelAccessoryView",
            bundle: nil
        )
        // 保存された印刷オプションから初期値を設定
        accessoryController.configureDefaults(
            from: presetData?.printOptions,
            hasHeader: config.headerAttributedString != nil,
            hasFooter: config.footerAttributedString != nil,
            hasInvisibles: config.invisibleCharacterOptions != .none
        )
        // ビューのロードを強制（プロパティアクセスのため）
        _ = accessoryController.view

        // 「選択部分」印刷用の選択範囲を取得する。
        // 書類比較などで textView が独自のテキストストレージを表示している場合は
        // 範囲が対応しないので選択部分印刷を無効にする。
        let selectionRange: NSRange? = {
            guard let textView = windowController.currentTextView(),
                  textView.textStorage === config.textStorage else { return nil }
            let range = textView.selectedRange()
            guard range.length > 0, NSMaxRange(range) <= config.textStorage.length else { return nil }
            return range
        }()

        // PrintPageViewを作成（ヘッダー・フッター付きのカスタム印刷ビュー）
        // printInfoの更新を反映するため、configのprintInfoを上書き
        let updatedConfig = PrintPageView.Configuration(
            textStorage: config.textStorage,
            selectionRange: selectionRange,
            printInfo: printInfo,
            isVerticalLayout: config.isVerticalLayout,
            headerAttributedString: config.headerAttributedString,
            footerAttributedString: config.footerAttributedString,
            headerColor: config.headerColor,
            footerColor: config.footerColor,
            documentName: config.documentName,
            filePath: config.filePath,
            dateModified: config.dateModified,
            documentProperties: config.documentProperties,
            textBackgroundColor: config.textBackgroundColor,
            isPlainText: config.isPlainText,
            defaultFont: config.defaultFont,
            defaultTextColor: config.defaultTextColor,
            invisibleCharacterOptions: config.invisibleCharacterOptions,
            invisibleCharacterColor: config.invisibleCharacterColor,
            lineBreakingType: config.lineBreakingType,
            lineNumberMode: config.lineNumberMode,
            lineNumberColor: config.lineNumberColor
        )
        let printView = PrintPageView(configuration: updatedConfig)

        // アクセサリコントローラとPrintPageViewを相互接続
        printView.accessoryController = accessoryController
        accessoryController.printPageView = printView

        // 初期状態で不可視文字の表示を同期
        printView.updateInvisibleCharacterDisplay()

        // カスタムビューの印刷操作を作成
        let printOperation = NSPrintOperation(view: printView, printInfo: printInfo)
        printOperation.showsPrintPanel = true
        printOperation.showsProgressPanel = true

        // アクセサリコントローラを印刷パネルに追加
        printOperation.printPanel.addAccessoryController(accessoryController)

        // 選択範囲があるときだけ印刷パネルに「選択部分」を表示する
        if selectionRange != nil {
            printOperation.printPanel.options.insert(.showsPrintSelection)
        }

        // 印刷操作中にアクセサリコントローラを保持
        self.printAccessoryController = accessoryController

        return printOperation
    }

    /// 印刷ダイアログ表示と完了処理をオーバーライド
    /// 印刷操作完了後にアクセサリコントローラの設定をpresetDataに保存する
    @IBAction override func printDocument(_ sender: Any?) {
        self.print(withSettings: [:], showPrintPanel: true, delegate: self,
                   didPrint: #selector(documentDidPrint(_:success:contextInfo:)),
                   contextInfo: nil)
    }

    @objc private func documentDidPrint(_ document: NSDocument, success: Bool, contextInfo: UnsafeMutableRawPointer?) {
        // アクセサリコントローラの設定をpresetDataに保存（印刷/キャンセルに関わらず）
        if let ctrl = printAccessoryController {
            presetData?.printOptions = ctrl.toPrintOptionsData()
        }
        // アクセサリコントローラの参照を解放
        printAccessoryController = nil
    }

    // MARK: - Display Name

    override var displayName: String! {
        get {
            // ユーザが明示的に保存していない (= まだ untitled 扱い) 間は、
            // AppKit が autosavesInPlace の autosave で fileURL を autosave 先 URL
            // (例: iCloud Documents/名称未設定 N.txt) にセットしてきても、
            // プリセット由来のカスタム名 (例: yyyy-MM-dd HH-mm-ss) を最優先で返す。
            if !hasBeenUserSaved {
                if let customName = untitledDocumentName {
                    return customName
                }
                // untitledDocumentName が nil の状態。save() の冒頭で untitledDocumentName
                // を nil にした直後の super.save 実行中に displayName が読まれるケースが
                // 該当する。このとき fileURL がセットされていれば (= 既に書き込み先 URL が
                // 決まっている) それを使う。ここで generateUntitledDocumentName() を
                // 呼んでしまうと現在時刻で新しい名前が生成され、タイトルバーが一瞬
                // 「新しい日時」→「保存名」と切り替わってちらつく不具合になる。
                if fileURL != nil {
                    return super.displayName
                }
                // 新規ドキュメントでまだ名前が未生成: 遅延生成
                generateUntitledDocumentName()
                return untitledDocumentName ?? super.displayName
            }
            // ユーザが明示的に保存済み → 通常のファイル名を返す
            return super.displayName
        }
        set {
            // タイトルバーからのリネームや明示的保存時に NSDocument が displayName を
            // セットした場合は、untitledDocumentName をクリアしてファイル名を優先する。
            // 一方、ユーザがまだ保存していない (autosave 由来の setDisplayName) のときは
            // クリアしないことで、プリセット由来のユーザ向け名前を保持する。
            if hasBeenUserSaved {
                untitledDocumentName = nil
            }
            super.displayName = newValue
        }
    }

    /// 新規ドキュメント名を生成（presetDataの設定に基づく）
    private func generateUntitledDocumentName() {
        let localizedUntitled = "Untitled".localized

        guard let presetData = self.presetData else {
            // presetDataがない場合はデフォルト（Untitled）
            Document.untitledCounter += 1
            if Document.untitledCounter > 1 {
                untitledDocumentName = "\(localizedUntitled) \(Document.untitledCounter)"
            } else {
                untitledDocumentName = localizedUntitled
            }
            return
        }

        let nameType = presetData.format.newDocNameType

        switch nameType {
        case .untitled:
            // Untitled #
            Document.untitledCounter += 1
            if Document.untitledCounter > 1 {
                untitledDocumentName = "\(localizedUntitled) \(Document.untitledCounter)"
            } else {
                untitledDocumentName = localizedUntitled
            }

        case .dateTime:
            // YYYY-MM-DD HH-mm-ss
            let formatter = DateFormatter()
            formatter.dateFormat = "yyyy-MM-dd HH-mm-ss"
            untitledDocumentName = formatter.string(from: Date())

        case .dateWithSerial:
            // YYYY-MM-DD-###
            let dateFormatter = DateFormatter()
            dateFormatter.dateFormat = "yyyy-MM-dd"
            let dateString = dateFormatter.string(from: Date())

            // その日のシリアル番号を取得・更新
            let serial = (Document.dailySerialNumbers[dateString] ?? 0) + 1
            Document.dailySerialNumbers[dateString] = serial
            untitledDocumentName = "\(dateString)-\(String(format: "%03d", serial))"

        case .systemShortDate:
            // System Short Date #
            let formatter = DateFormatter()
            formatter.dateStyle = .short
            formatter.timeStyle = .none
            let dateString = formatter.string(from: Date())

            // シリアル番号を追加
            Document.untitledCounter += 1
            if Document.untitledCounter > 1 {
                untitledDocumentName = "\(dateString) \(Document.untitledCounter)"
            } else {
                untitledDocumentName = dateString
            }

        case .systemLongDate:
            // System Long Date #
            let formatter = DateFormatter()
            formatter.dateStyle = .long
            formatter.timeStyle = .none
            let dateString = formatter.string(from: Date())

            // シリアル番号を追加
            Document.untitledCounter += 1
            if Document.untitledCounter > 1 {
                untitledDocumentName = "\(dateString) \(Document.untitledCounter)"
            } else {
                untitledDocumentName = dateString
            }

        case .preferencesDate:
            // Preferences General Date #
            // CalendarDateHelperを使用して日付フォーマットを取得
            let dateType = UserDefaults.standard.integer(forKey: UserDefaults.Keys.dateFormatType)
            let dateString = CalendarDateHelper.descriptionOfDateType(dateType)

            // シリアル番号を追加
            Document.untitledCounter += 1
            if Document.untitledCounter > 1 {
                untitledDocumentName = "\(dateString) \(Document.untitledCounter)"
            } else {
                untitledDocumentName = dateString
            }
        }
    }

    // MARK: - Save Panel
    // → Moved to Document+Export.swift

    // MARK: - Export
    // → Moved to Document+Export.swift

    /// エクスポートパネルのフォーマットポップアップ変更時コールバック（Document+Export.swift から使用）
    var exportFormatAction: (() -> Void)?
    /// エクスポートパネルのエンコーディングポップアップ変更時コールバック（Document+Export.swift から使用）
    var exportEncodingAction: (() -> Void)?

    // MARK: - RTF Data Detection
    // → Moved to Document+FileIO.swift
}

