import AppKit
import Testing
@testable import Qlipper

@MainActor @Test func excludedCopiesStaySkipped() {
    let board = NSPasteboard.withUniqueName()
    defer { board.releaseGlobally() }
    var clipboard = Clipboard(board)
    board.clearContents()
    board.setString("foreground", forType: .string)
    #expect(clipboard.readChange(frontmost: "com.apple.Passwords") == nil)
    #expect(clipboard.readChange(frontmost: "com.apple.TextEdit") == nil)

    clipboard = Clipboard(board, excludedApps: ["com.example.private"])
    board.clearContents()
    board.setString("background", forType: .string)
    board.setString("com.example.private", forType: .init("org.nspasteboard.source"))
    #expect(clipboard.readChange(frontmost: "com.apple.TextEdit") == nil)
    #expect(clipboard.readChange() == nil)

    board.clearContents()
    board.setString("quick switch", forType: .string)
    clipboard.appDeactivated("com.example.private")
    #expect(clipboard.readChange() == nil)

    board.clearContents()
    board.setString("normal", forType: .string)
    board.setString("com.apple.TextEdit", forType: .init("org.nspasteboard.source"))
    clipboard.appDeactivated("com.apple.TextEdit")
    #expect(clipboard.readChange(frontmost: "com.apple.TextEdit") == "normal")
}

@MainActor @Test func excludedAppsMenu() throws {
    _ = NSApplication.shared
    let suite = UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let settings = ExclusionSettings(defaults: defaults)
    let parent = NSMenu()
    settings.addSettings(to: parent)
    let submenu = try #require(parent.item(withTitle: "Settings")?.submenu)
    let menu = try #require(submenu.item(withTitle: "Excluded Apps")?.submenu)
    #expect(menu.items.first?.title == "Add App…")
    #expect(menu.items.last?.toolTip == "com.apple.Passwords")
    let board = NSPasteboard.withUniqueName()
    defer { board.releaseGlobally() }
    var clipboard = Clipboard(board)
    settings.onChange = { clipboard.excludedApps = $0 }

    let remove = try #require(menu.items.last?.submenu)
    #expect(remove.items.first?.title == "Remove")
    remove.performActionForItem(at: 0)
    #expect(menu.items.count == 1)
    #expect(ExclusionSettings(defaults: defaults).apps.isEmpty)
    #expect(clipboard.excludedApps.isEmpty)
    board.clearContents()
    board.setString("allowed", forType: .string)
    #expect(clipboard.readChange(frontmost: "com.apple.Passwords") == "allowed")

    settings.addApp("com.example.private")
    settings.addApp("com.example.private")
    #expect(menu.items.count == 3)
    #expect(menu.items.last?.title == "com.example.private")
    #expect(ExclusionSettings(defaults: defaults).apps == ["com.example.private"])
    board.clearContents()
    board.setString("excluded", forType: .string)
    #expect(clipboard.readChange(frontmost: "com.example.private") == nil)
}
