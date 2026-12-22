import AppKit
import CryptoKit
import Testing
@testable import Qlipper

@MainActor @Test func imageHistoryRoundTrip() async throws {
    let board = NSPasteboard.withUniqueName()
    defer { board.releaseGlobally() }
    var clipboard = Clipboard(board)
    let image = try #require(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 4, pixelsHigh: 4,
        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
        colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
    let png = try #require(image.representation(using: .png, properties: [:]))
    board.clearContents()
    board.setData(png, forType: .png)
    let captured = clipboard.readChange()
    let content = try #require(captured)
    let url = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: url) }
    let key = SymmetricKey(size: .bits256)
    let store = try History(path: url.path, key: key)
    try await store.append(content)
    let reopened = try History(path: url.path, key: key)
    try await reopened.append(content)
    let page = try await reopened.page(matching: "image")
    #expect(page.count == 1)
    let clip = try #require(page.first)
    #expect(clip.thumbnail.flatMap { NSImage(data: $0) } != nil)
    let saved = try await reopened.content(for: clip)
    #expect(saved == content)
    #expect(try Data(contentsOf: url).range(of: png) == nil)
    board.clearContents()
    #expect(clipboard.write(saved) == true)
    #expect(board.data(forType: .png) == png)
    #expect(clipboard.readChange() == nil)
}

@MainActor @Test func multipleItemsAndFormats() async throws {
    let board = NSPasteboard.withUniqueName()
    defer { board.releaseGlobally() }
    var clipboard = Clipboard(board)
    let first = NSPasteboardItem()
    first.setString("sample", forType: .string)
    first.setString("<b>sample</b>", forType: .html)
    let second = NSPasteboardItem()
    second.setString("file:///tmp/example.txt", forType: .fileURL)
    let custom = NSPasteboard.PasteboardType("app.qlipper.test")
    let bytes = Data([0, 255, 42])
    second.setData(bytes, forType: custom)
    board.clearContents()
    #expect(board.writeObjects([first, second]))
    let captured = clipboard.readChange()
    let content = try #require(captured)
    let store = try History(path: ":memory:", key: SymmetricKey(size: .bits256))
    try await store.append(content)
    try await store.append(content)
    let page = try await store.page(matching: "example.txt")
    #expect(page.count == 1)
    let clip = try #require(page.first)
    let restored = try await store.content(for: clip)
    #expect(clipboard.write(restored) == true)
    let items = try #require(board.pasteboardItems)
    try #require(items.count == 2)
    #expect(items[0].string(forType: .string) == "sample")
    #expect(items[0].string(forType: .html) == "<b>sample</b>")
    #expect(items[1].string(forType: .fileURL) == "file:///tmp/example.txt")
    #expect(items[1].data(forType: custom) == bytes)
}

@MainActor @Test func concealedSecondItemSkipsWholeCopy() {
    let board = NSPasteboard.withUniqueName()
    defer { board.releaseGlobally() }
    var clipboard = Clipboard(board)
    let first = NSPasteboardItem()
    first.setString("public", forType: .string)
    let second = NSPasteboardItem()
    second.setData(Data([1]), forType: .png)
    second.setData(Data(), forType: .init("org.nspasteboard.ConcealedType"))
    board.clearContents()
    #expect(board.writeObjects([first, second]))
    #expect(clipboard.readChange() == nil)
}

@Test func binaryCopiesCompareBytesAndRejectReusedRowIDs() async throws {
    let start = Date(timeIntervalSince1970: 1000000)
    let store = try History(path: ":memory:", key: SymmetricKey(size: .bits256),
                            retention: Retention(days: 1), now: start)
    let type = "app.qlipper.binary"
    let first = PasteboardContent(items: [[.init(type: type, data: Data([1]))]])
    let second = PasteboardContent(items: [[.init(type: type, data: Data([2]))]])
    try await store.append(first, now: start)
    try await store.append(second, now: start)
    try await store.append(second, now: start)
    let clips = try await store.page(matching: "")
    try #require(clips.count == 2)
    #expect(clips[0].text == clips[1].text)
    #expect(try await store.content(for: clips[0]) == second)
    #expect(try await store.content(for: clips[1]) == first)
    let tomorrow = start.addingTimeInterval(86400)
    try await store.expire(now: tomorrow)
    await #expect(throws: HistoryError.self) { try await store.content(for: clips[1]) }
    try await store.append(second, now: tomorrow)
    await #expect(throws: HistoryError.self) { try await store.content(for: clips[1]) }
}

@Test func textAndFormattedCopiesRemainDistinct() async throws {
    let store = try History(path: ":memory:", key: SymmetricKey(size: .bits256))
    let plain = PasteboardContent("same")
    let rich = PasteboardContent(items: [plain.items[0] + [.init(type: "public.html", data: Data("<b>same</b>".utf8))]])
    try await store.append(plain)
    try await store.append(rich)
    let clips = try await store.page(matching: "same")
    try #require(clips.count == 2)
    #expect(try await store.content(for: clips[0]) == rich)
    #expect(try await store.content(for: clips[1]) == plain)
}
