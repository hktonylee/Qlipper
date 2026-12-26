import AppKit
import UniformTypeIdentifiers

@MainActor
final class Picker: NSPanel, NSTableViewDataSource, NSTableViewDelegate, NSSearchFieldDelegate {
    static let imageRowHeights = 36.0...180.0
    private let defaults: UserDefaults
    private var maxImageRowHeight = CGFloat(imageRowHeights.lowerBound)
    private var imageSizes = [Int64: NSSize]()
    private let search = NSSearchField()
    private let table = NSTableView()
    private let footer = NSTextField(labelWithString: "")
    private let history: History
    private let openSettings: () -> Void
    private let choose: (Clip) -> Void
    private var clips = [Clip]()
    private var loading: Task<Void, Never>?
    private var more = false

    override var canBecomeKey: Bool { true }

    init(history: History, defaults: UserDefaults = .standard,
         openSettings: @escaping () -> Void, choose: @escaping (Clip) -> Void) {
        self.defaults = defaults
        self.history = history
        self.openSettings = openSettings
        self.choose = choose
        super.init(contentRect: NSRect(x: 0, y: 0, width: 540, height: 390),
                   styleMask: [.titled, .nonactivatingPanel, .fullSizeContentView],
                   backing: .buffered, defer: false)
        titleVisibility = .hidden
        titlebarAppearsTransparent = true
        level = .floating
        collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        isMovableByWindowBackground = true

        search.placeholderString = "Search clipboard history"
        search.controlSize = .large
        search.font = .systemFont(ofSize: 18)
        search.drawsBackground = false
        search.focusRingType = .none
        search.delegate = self
        let column = NSTableColumn(identifier: .init("text"))
        table.addTableColumn(column)
        table.headerView = nil
        table.rowHeight = CGFloat(Self.imageRowHeights.lowerBound)
        table.style = .plain
        table.backgroundColor = .clear
        table.delegate = self
        table.dataSource = self
        table.target = self
        table.action = #selector(clickRow)
        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.documentView = table
        table.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle

        let topRule = NSBox()
        let bottomRule = NSBox()
        topRule.boxType = .separator
        bottomRule.boxType = .separator
        footer.alignment = .center
        footer.font = .systemFont(ofSize: 12)
        footer.textColor = .secondaryLabelColor
        let gear = NSImage(systemSymbolName: "gearshape", accessibilityDescription: "Settings")
        let settings = NSButton(image: gear ?? NSImage(), target: self, action: #selector(clickSettings))
        settings.isBordered = false
        settings.contentTintColor = .secondaryLabelColor
        settings.toolTip = "Settings…"
        settings.widthAnchor.constraint(equalToConstant: 24).isActive = true
        settings.heightAnchor.constraint(equalToConstant: 24).isActive = true
        let spacer = NSView()
        let footerRow = NSStackView(views: [spacer, footer, settings])
        footerRow.alignment = .centerY
        spacer.widthAnchor.constraint(equalTo: settings.widthAnchor).isActive = true
        let stack = NSStackView(views: [search, topRule, scroll, bottomRule, footerRow])
        stack.orientation = .vertical
        stack.alignment = .width
        stack.spacing = 8
        stack.edgeInsets = .init(top: 12, left: 12, bottom: 10, right: 12)
        contentView = stack
        footer.setContentHuggingPriority(.init(1), for: .horizontal)
        table.sizeLastColumnToFit()
    }

    func show() {
        center()
        makeKeyAndOrderFront(nil)
        makeFirstResponder(search)
        reload()
    }

    override func resignKey() {
        super.resignKey()
        orderOut(nil)
    }

    override func orderOut(_ sender: Any?) {
        loading?.cancel()
        loading = nil
        more = false
        clips.removeAll()
        imageSizes.removeAll()
        table.reloadData()
        search.stringValue = ""
        super.orderOut(sender)
    }

    func controlTextDidChange(_ notification: Notification) { reload() }

    private func reload() {
        let height = defaults.double(forKey: "maxImageRowHeight").rounded()
        maxImageRowHeight = CGFloat(min(max(height, Self.imageRowHeights.lowerBound), Self.imageRowHeights.upperBound))
        loading?.cancel()
        loading = nil
        clips.removeAll()
        imageSizes.removeAll()
        more = false
        table.reloadData()
        footer.stringValue = "Searching…"
        loadPage()
    }

    private func loadPage() {
        guard loading == nil else { return }
        let query = search.stringValue
        let cursor = clips.last?.id ?? .max
        loading = Task {
            do {
                let page = try await history.page(matching: query, before: cursor)
                try Task.checkCancellation()
                let first = clips.isEmpty
                for clip in page {
                    guard let data = clip.thumbnail, let image = NSImage(data: data) else { continue }
                    imageSizes[clip.id] = fittedSize(image.size, thumbnail: true)
                }
                clips += page
                more = page.count == 100
                loading = nil
                table.reloadData()
                if first && !clips.isEmpty { select(0) }
                footer.stringValue = clips.isEmpty
                    ? (query.isEmpty ? "Copy something to start your history" : "No matches")
                    : (CGPreflightPostEventAccess() ? "↩ Paste" : "↩ Copy, then press ⌘V") + "      ↑↓ Navigate      ⌘⌫ Delete      Esc Close"
            } catch {
                guard !Task.isCancelled else { return }
                loading = nil
                more = false
                footer.stringValue = "Couldn’t read encrypted history."
            }
        }
    }

    private func fittedSize(_ size: NSSize, thumbnail: Bool = false) -> NSSize {
        let maxWidth = table.tableColumns[0].width * 0.65
        var scale = min(maxImageRowHeight / size.height, maxWidth / size.width)
        // A capped thumbnail only tells us the aspect ratio until the larger preview loads.
        if !thumbnail || max(size.width, size.height) < CGFloat(PasteboardContent.previewPixels) {
            scale = min(1, scale)
        }
        return NSSize(width: size.width * scale, height: size.height * scale)
    }

    func numberOfRows(in tableView: NSTableView) -> Int { clips.count }

    func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat {
        if let size = imageSizes[clips[row].id] {
            return max(tableView.rowHeight, ceil(size.height))
        }
        let lines = Self.previewLines(clips[row].text)
        return tableView.rowHeight + CGFloat(lines.count - 1) * 17
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        if more && row >= clips.count - 10 { loadPage() }
        let label = NSTextField(labelWithString: "")
        label.attributedStringValue = Self.preview(clips[row].text, matching: search.stringValue)
        label.maximumNumberOfLines = 3
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        label.lineBreakMode = .byTruncatingTail
        let icon = NSImageView()
        let cell = NSStackView(views: [icon, label])
        cell.alignment = .centerY
        cell.spacing = 10
        cell.edgeInsets = .init(top: 0, left: 3, bottom: 0, right: 5)
        let clip = clips[row]
        if let size = imageSizes[clip.id], let thumbnail = clip.thumbnail {
            icon.image = NSImage(systemSymbolName: "photo", accessibilityDescription: clip.text)
            let preview = NSImageView()
            cell.insertArrangedSubview(preview, at: 1)
            if Self.isImageFormatTitle(clip.text) {
                label.removeFromSuperview()
                cell.addArrangedSubview(NSView())
            }
            preview.image = NSImage(data: thumbnail)
            preview.imageAlignment = .alignLeft
            preview.imageScaling = .scaleProportionallyUpOrDown
            let width = preview.widthAnchor.constraint(equalToConstant: size.width)
            let height = preview.heightAnchor.constraint(equalToConstant: size.height)
            NSLayoutConstraint.activate([width, height])
            label.maximumNumberOfLines = min(3, Int(max(tableView.rowHeight, size.height) / 17))
            let pixels = Int(ceil(max(size.width, size.height) * backingScaleFactor))
            if pixels > PasteboardContent.previewPixels {
                Task { [weak self, weak preview, weak label, history] in
                    guard preview != nil, let data = try? await history.thumbnail(for: clip, maxPixels: pixels),
                          let larger = NSImage(data: data), let self, let preview,
                          table.row(for: preview) == row, clips.indices.contains(row), clips[row] == clip else { return }
                    preview.image = larger
                    let fitted = fittedSize(larger.size)
                    imageSizes[clip.id] = fitted
                    width.constant = fitted.width
                    height.constant = fitted.height
                    if ceil(fitted.height) != ceil(size.height) {
                        label?.maximumNumberOfLines = min(3, Int(max(table.rowHeight, fitted.height) / 17))
                        await NSAnimationContext.runAnimationGroup { context in
                            context.duration = 0
                            table.noteHeightOfRows(withIndexesChanged: IndexSet(integer: row))
                        }
                    }
                }
            }
        } else {
            let symbol = clips[row].payloadTag == nil ? "doc.text" : "doc.on.clipboard"
            icon.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        }
        icon.contentTintColor = .secondaryLabelColor
        return cell
    }

    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
        PickerRow()
    }

    private static func isImageFormatTitle(_ text: String) -> Bool {
        let suffix = " image"
        guard text.hasSuffix(suffix) else { return false }
        let format = String(text.dropLast(suffix.count))
        let type = format == format.uppercased() ? UTType(filenameExtension: format) : UTType(format)
        return type?.conforms(to: .image) == true
    }

    private static func previewLines(_ text: String) -> [Substring] {
        let snippet = text.prefix(300).trimmingCharacters(in: .newlines)
        var lines = snippet.split(maxSplits: 3, omittingEmptySubsequences: false, whereSeparator: \.isNewline)
        if lines.count > 3 {
            lines.removeLast()
            lines[2].append("…")
        }
        return lines
    }

    static func preview(_ text: String, matching query: String) -> NSAttributedString {
        let snippet = previewLines(text).joined(separator: "\n")
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byTruncatingTail
        let result = NSMutableAttributedString(string: snippet, attributes: [
            .font: NSFont.systemFont(ofSize: 14), .paragraphStyle: paragraph
        ])
        var remaining = snippet[...]
        while let range = remaining.range(of: query, options: .caseInsensitive, locale: .current) {
            result.addAttribute(.font, value: NSFont.boldSystemFont(ofSize: 14),
                                range: NSRange(range, in: snippet))
            remaining = remaining[range.upperBound...]
        }
        return result
    }

    private func select(_ row: Int) {
        guard clips.indices.contains(row) else { return }
        table.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        table.scrollRowToVisible(row)
    }

    @objc private func clickSettings() {
        orderOut(nil)
        openSettings()
    }

    @objc private func clickRow() { accept(table.clickedRow) }

    private func accept(_ row: Int) {
        guard clips.indices.contains(row) else { return }
        let clip = clips[row]
        orderOut(nil)
        choose(clip)
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard event.keyCode == 51, event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command else {
            return super.performKeyEquivalent(with: event)
        }
        let row = table.selectedRow
        guard !event.isARepeat, clips.indices.contains(row) else { return true }
        let clip = clips[row]
        Task {
            do {
                try await history.delete(clip)
                guard let index = clips.firstIndex(of: clip) else { return }
                clips.remove(at: index)
                if clips.isEmpty {
                    reload()
                } else {
                    table.reloadData()
                    select(min(index, clips.count - 1))
                }
            } catch {
                footer.stringValue = "Couldn’t delete this entry."
            }
        }
        return true
    }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown {
            switch event.keyCode {
            case 53: orderOut(nil)
            case 36, 76: accept(table.selectedRow)
            case 125: select(table.selectedRow + 1)
            case 126: select(table.selectedRow - 1)
            default: super.sendEvent(event)
            }
        } else {
            super.sendEvent(event)
        }
    }
}

private final class PickerRow: NSTableRowView {
    override var interiorBackgroundStyle: NSView.BackgroundStyle { .normal }

    override func drawSelection(in dirtyRect: NSRect) {
        NSColor.controlAccentColor.withAlphaComponent(0.16).setFill()
        NSBezierPath(roundedRect: bounds, xRadius: 8, yRadius: 8).fill()
        NSColor.controlAccentColor.setFill()
        let bar = NSRect(x: 0, y: bounds.midY - 9, width: 3, height: 18)
        NSBezierPath(roundedRect: bar, xRadius: 1.5, yRadius: 1.5).fill()
    }
}
