import AppKit
import CryptoKit
import Testing
@testable import Qlipper

@MainActor @Test func pickerPreview() {
    let result = Picker.preview("📋 HAX\nhax", matching: "hax")
    #expect(result.string == "📋 HAX\nhax")
    for index in [3, 7] {
        #expect(result.attribute(.font, at: index, effectiveRange: nil) as? NSFont == .boldSystemFont(ofSize: 14))
    }
    #expect(result.attribute(.font, at: 6, effectiveRange: nil) as? NSFont == .systemFont(ofSize: 14))
    let long = String(repeating: "a", count: 301)
    #expect(Picker.preview(long, matching: "").length == 300)
    #expect(Picker.preview(long, matching: "x") == Picker.preview(long, matching: ""))
}

@MainActor @Test func multilinePreview() {
    #expect(Picker.preview("one\r\n  two\n", matching: "").string == "one\n  two")
    #expect(Picker.preview("one\n\nthree", matching: "").string == "one\n\nthree")
    #expect(Picker.preview("one\ntwo\nthree\nfour", matching: "").string == "one\ntwo\nthree…")
}

@MainActor @Test(arguments: [(1600, 400, nil), (400, 1600, nil), (80, 60, "Reference image"), (16, 12, nil)])
func imageRowHeightPreference(pixelsWide: Int, pixelsHigh: Int, caption: String?) async throws {
    _ = NSApplication.shared
    let suite = UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let store = try History(path: ":memory:", key: SymmetricKey(size: .bits256))
    let bitmap = try #require(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixelsWide, pixelsHigh: pixelsHigh,
        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
        colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
    let data = try #require(bitmap.representation(using: .png, properties: [:]))
    try await store.append("plain")
    var item = [PasteboardContent.Representation(type: "public.png", data: data)]
    if let caption {
        item.append(.init(type: NSPasteboard.PasteboardType.string.rawValue, data: Data(caption.utf8)))
    }
    try await store.append(PasteboardContent(items: [item]))
    let picker = Picker(history: store, defaults: defaults, openSettings: {}) { _ in }
    defer { picker.orderOut(nil) }
    let scroll = try #require(picker.contentView?.subviews.compactMap { $0 as? NSScrollView }.first)
    let table = try #require(scroll.documentView as? NSTableView)
    picker.contentView?.layoutSubtreeIfNeeded()
    for (setting, height) in [(0, 36), (100, 100), (999, 180)] {
        if setting != 0 { defaults.set(setting, forKey: "maxImageRowHeight") }
        picker.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification))
        for _ in 0..<100 where table.numberOfRows != 2 { try await Task.sleep(for: .milliseconds(10)) }
        try #require(table.numberOfRows == 2)
        #expect(table.rect(ofRow: 1).height == 36)
        picker.contentView?.layoutSubtreeIfNeeded()
        let cell = try #require(table.view(atColumn: 0, row: 0, makeIfNecessary: true) as? NSStackView)
        let symbol = try #require(cell.arrangedSubviews.first as? NSImageView)
        #expect(symbol.image != nil)
        let icon = try #require(cell.arrangedSubviews.dropFirst().first as? NSImageView)
        let width = CGFloat(pixelsWide)
        let scale = min(1, CGFloat(height) / CGFloat(pixelsHigh), cell.bounds.width * 0.65 / width)
        let expectedWidth = width * scale
        let expectedHeight = CGFloat(pixelsHigh) * scale
        let pixels = min(pixelsWide, Int(expectedWidth * picker.backingScaleFactor))
        for _ in 0..<100 where (icon.image?.representations.first?.pixelsWide ?? 0) < pixels {
            try await Task.sleep(for: .milliseconds(10))
        }
        cell.layoutSubtreeIfNeeded()
        let labels = cell.arrangedSubviews.compactMap { ($0 as? NSTextField)?.stringValue }
        #expect(labels == (caption.map { [$0] } ?? []))
        #expect(abs(icon.frame.minX - symbol.frame.maxX - cell.spacing) <= 2)
        #expect(icon.imageAlignment == .alignLeft)
        #expect((icon.image?.representations.first?.pixelsWide ?? 0) >= pixels)
        #expect(abs(symbol.frame.minX - 3) < 1)
        #expect(abs(icon.bounds.width - expectedWidth) < 1)
        #expect(abs(icon.bounds.height - expectedHeight) < 1)
        #expect(abs(table.rect(ofRow: 0).height - max(36, ceil(expectedHeight))) <= 1)
        picker.orderOut(nil)
    }
}
