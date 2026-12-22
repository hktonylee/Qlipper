import AppKit
import Testing

@MainActor @Test func paperclipIcons() throws {
    let icons = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent().appending(path: "Icons")
    let app = try #require(NSImage(contentsOf: icons.appending(path: "AppIcon.icns")))
    let sizes = Set(app.representations.map(\.pixelsWide))
    #expect(sizes == [16, 32, 64, 128, 256, 512, 1024])
    let menu = try #require(NSImage(contentsOf: icons.appending(path: "PaperclipTemplate.svg")))
    #expect(menu.size == NSSize(width: 18, height: 18))
    #expect(menu.isValid)
}
