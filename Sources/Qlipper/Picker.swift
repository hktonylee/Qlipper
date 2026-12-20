import AppKit

@MainActor
final class Picker: NSPanel, NSTableViewDataSource, NSTableViewDelegate, NSSearchFieldDelegate {
    private let search = NSSearchField()
    private let table = NSTableView()
    private let footer = NSTextField(labelWithString: "")
    private let history: History
    private let choose: (String) -> Void
    private var clips = [Clip]()
    private var loading: Task<Void, Never>?
    private var more = false

    override var canBecomeKey: Bool { true }

    init(history: History, choose: @escaping (String) -> Void) {
        self.history = history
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
        search.delegate = self
        let column = NSTableColumn(identifier: .init("text"))
        table.addTableColumn(column)
        table.headerView = nil
        table.rowHeight = 32
        table.style = .inset
        table.delegate = self
        table.dataSource = self
        table.target = self
        table.action = #selector(clickRow)
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.documentView = table
        table.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle

        footer.font = .systemFont(ofSize: 12)
        footer.textColor = .secondaryLabelColor
        let stack = NSStackView(views: [search, scroll, footer])
        stack.orientation = .vertical
        stack.alignment = .width
        stack.spacing = 10
        stack.edgeInsets = .init(top: 14, left: 14, bottom: 12, right: 14)
        contentView = stack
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
        table.reloadData()
        search.stringValue = ""
        super.orderOut(sender)
    }

    func controlTextDidChange(_ notification: Notification) { reload() }

    private func reload() {
        loading?.cancel()
        loading = nil
        clips.removeAll()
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
                clips += page
                more = page.count == 100
                loading = nil
                table.reloadData()
                if first && !clips.isEmpty { select(0) }
                footer.stringValue = clips.isEmpty
                    ? (query.isEmpty ? "Copy text to start your history" : "No matches")
                    : (AXIsProcessTrusted() ? "↩ Paste" : "↩ Copy, then press ⌘V") + "      ↑↓ Navigate      Esc Close"
            } catch {
                guard !Task.isCancelled else { return }
                loading = nil
                more = false
                footer.stringValue = "Couldn’t read encrypted history."
            }
        }
    }

    func numberOfRows(in tableView: NSTableView) -> Int { clips.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        if more && row >= clips.count - 10 { loadPage() }
        let label = NSTextField(labelWithString: clips[row].text.prefix(300)
            .replacingOccurrences(of: "\n", with: " ↵ "))
        label.lineBreakMode = .byTruncatingTail
        return label
    }

    private func select(_ row: Int) {
        guard clips.indices.contains(row) else { return }
        table.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        table.scrollRowToVisible(row)
    }

    @objc private func clickRow() { accept(table.clickedRow) }

    private func accept(_ row: Int) {
        guard clips.indices.contains(row) else { return }
        let text = clips[row].text
        orderOut(nil)
        choose(text)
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
