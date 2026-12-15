//
//  MarkdownImagesPreferencesViewController.swift
//  Jedit-open
//
//  設定の「Markdown の画像」。Markdown の画像を表示するために読み込みを許可したフォルダの一覧。
//  ＋ で足し、− で取り消す (LocalImageFolderAccess)。iOS 版の設定の
//  「Markdown の画像のフォルダ」と同じもの。
//

import Cocoa
import UniformTypeIdentifiers

class MarkdownImagesPreferencesViewController: NSViewController, NSTableViewDataSource, NSTableViewDelegate {

    private var folders: [URL] = []
    private var tableView: NSTableView!
    private var addRemoveControl: NSSegmentedControl!

    private enum Segment: Int {
        case add = 0
        case remove = 1
    }

    // MARK: - Lifecycle

    override func loadView() {
        self.view = NSView(frame: NSRect(x: 0, y: 0, width: 600, height: 440))
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        setupUI()
        reloadFolders()
    }

    override func viewWillAppear() {
        super.viewWillAppear()
        // 帯から許可したフォルダも出す
        reloadFolders()
    }

    // MARK: - UI Setup

    private func setupUI() {
        let descriptionLabel = NSTextField(wrappingLabelWithString:
            "Folders that Jedit may read to show images in Markdown documents. Images in these folders and the folders inside them are shown.".localized)
        descriptionLabel.font = NSFont.systemFont(ofSize: NSFont.systemFontSize)
        descriptionLabel.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(descriptionLabel)

        tableView = NSTableView()
        tableView.usesAlternatingRowBackgroundColors = true
        tableView.rowHeight = 38
        tableView.headerView = nil
        tableView.allowsMultipleSelection = true
        tableView.dataSource = self
        tableView.delegate = self

        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("folder"))
        column.resizingMask = .autoresizingMask
        tableView.addTableColumn(column)

        let scrollView = NSScrollView()
        scrollView.documentView = tableView
        scrollView.hasVerticalScroller = true
        scrollView.borderType = .bezelBorder
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(scrollView)

        addRemoveControl = NSSegmentedControl(
            images: [NSImage(named: NSImage.addTemplateName)!, NSImage(named: NSImage.removeTemplateName)!],
            trackingMode: .momentary,
            target: self,
            action: #selector(addRemoveClicked(_:)))
        addRemoveControl.segmentStyle = .smallSquare
        addRemoveControl.setToolTip("Add a Folder…".localized, forSegment: Segment.add.rawValue)
        addRemoveControl.setToolTip("Remove".localized, forSegment: Segment.remove.rawValue)
        addRemoveControl.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(addRemoveControl)

        let noteLabel = NSTextField(wrappingLabelWithString:
            "Documents that are open now keep showing their images until they are opened again.".localized)
        noteLabel.font = NSFont.systemFont(ofSize: NSFont.smallSystemFontSize)
        noteLabel.textColor = .secondaryLabelColor
        noteLabel.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(noteLabel)

        NSLayoutConstraint.activate([
            descriptionLabel.topAnchor.constraint(equalTo: view.topAnchor, constant: 20),
            descriptionLabel.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 20),
            descriptionLabel.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -20),

            scrollView.topAnchor.constraint(equalTo: descriptionLabel.bottomAnchor, constant: 12),
            scrollView.leadingAnchor.constraint(equalTo: descriptionLabel.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: descriptionLabel.trailingAnchor),

            addRemoveControl.topAnchor.constraint(equalTo: scrollView.bottomAnchor, constant: -1),
            addRemoveControl.leadingAnchor.constraint(equalTo: scrollView.leadingAnchor),

            noteLabel.topAnchor.constraint(equalTo: addRemoveControl.bottomAnchor, constant: 10),
            noteLabel.leadingAnchor.constraint(equalTo: descriptionLabel.leadingAnchor),
            noteLabel.trailingAnchor.constraint(equalTo: descriptionLabel.trailingAnchor),
            noteLabel.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -20),
        ])
    }

    private func reloadFolders() {
        folders = LocalImageFolderAccess.shared.allowedFolders
        tableView?.reloadData()
        updateRemoveButton()
    }

    private func updateRemoveButton() {
        addRemoveControl?.setEnabled(!tableView.selectedRowIndexes.isEmpty, forSegment: Segment.remove.rawValue)
    }

    // MARK: - Actions

    @objc private func addRemoveClicked(_ sender: NSSegmentedControl) {
        switch Segment(rawValue: sender.selectedSegment) {
        case .add:
            LocalImageFolderAccess.shared.requestAccess(for: [], documentURL: nil, window: view.window) { [weak self] _ in
                self?.reloadFolders()
            }
        case .remove:
            let selected = tableView.selectedRowIndexes.compactMap { $0 < folders.count ? folders[$0] : nil }
            for folder in selected {
                LocalImageFolderAccess.shared.removeFolder(folder)
            }
            reloadFolders()
        case nil:
            break
        }
    }

    // MARK: - NSTableViewDataSource

    func numberOfRows(in tableView: NSTableView) -> Int {
        return folders.count
    }

    // MARK: - NSTableViewDelegate

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let identifier = NSUserInterfaceItemIdentifier("FolderCell")
        let cell = tableView.makeView(withIdentifier: identifier, owner: self) as? FolderCellView ?? {
            let cell = FolderCellView()
            cell.identifier = identifier
            return cell
        }()
        let folder = folders[row]
        cell.nameField.stringValue = FileManager.default.displayName(atPath: folder.path)
            .precomposedStringWithCanonicalMapping
        cell.locationField.stringValue = LocalImageFolderAccess.locationDescription(of: folder)
        cell.imageView?.image = NSWorkspace.shared.icon(for: .folder)
        return cell
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        updateRemoveButton()
    }
}

/// 一覧の 1 行: フォルダのアイコン、名前、場所
private final class FolderCellView: NSTableCellView {

    let nameField = NSTextField(labelWithString: "")
    let locationField = NSTextField(labelWithString: "")

    init() {
        super.init(frame: .zero)
        let icon = NSImageView()
        icon.translatesAutoresizingMaskIntoConstraints = false
        imageView = icon
        addSubview(icon)

        nameField.font = NSFont.systemFont(ofSize: NSFont.systemFontSize)
        nameField.lineBreakMode = .byTruncatingTail
        locationField.font = NSFont.systemFont(ofSize: NSFont.smallSystemFontSize)
        locationField.textColor = .secondaryLabelColor
        locationField.lineBreakMode = .byTruncatingMiddle
        for field in [nameField, locationField] {
            field.translatesAutoresizingMaskIntoConstraints = false
            field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            addSubview(field)
        }
        textField = nameField

        NSLayoutConstraint.activate([
            icon.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4),
            icon.centerYAnchor.constraint(equalTo: centerYAnchor),
            icon.widthAnchor.constraint(equalToConstant: 24),
            icon.heightAnchor.constraint(equalToConstant: 24),

            nameField.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 6),
            nameField.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4),
            nameField.topAnchor.constraint(equalTo: topAnchor, constant: 3),

            locationField.leadingAnchor.constraint(equalTo: nameField.leadingAnchor),
            locationField.trailingAnchor.constraint(equalTo: nameField.trailingAnchor),
            locationField.topAnchor.constraint(equalTo: nameField.bottomAnchor, constant: 1),
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}
