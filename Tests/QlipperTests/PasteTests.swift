import AppKit
import Carbon.HIToolbox
import Testing
@testable import Qlipper

@MainActor @Test func pasteTargetsOriginalApp() async {
    let board = NSPasteboard.withUniqueName()
    defer { board.releaseGlobally() }
    var clipboard = Clipboard(board)
    #expect(clipboard.write(PasteboardContent("selected")) == true)
    let target = getpid() + 1
    var events = [CGEventType]()
    let posted = await clipboard.paste(to: target, frontmost: { target }) { pid, event in
        #expect(pid == target)
        #expect(event.flags == .maskCommand)
        #expect(event.getIntegerValueField(.keyboardEventKeycode) == Int64(kVK_ANSI_V))
        events.append(event.type)
    }
    #expect(posted)
    #expect(events == [.keyDown, .keyUp])
    #expect(board.string(forType: .string) == "selected")
}

@MainActor @Test func skipPasteWhenTargetOrClipboardChanges() async {
    let board = NSPasteboard.withUniqueName()
    defer { board.releaseGlobally() }
    var clipboard = Clipboard(board)
    #expect(clipboard.write(PasteboardContent("selected")) == true)
    let target = getpid() + 1
    let unexpected: (pid_t, CGEvent) -> Void = { _, _ in Issue.record("Unexpected paste") }
    #expect(await clipboard.paste(to: getpid(), frontmost: { getpid() }, post: unexpected) == false)
    #expect(await clipboard.paste(to: target, frontmost: { nil }, post: unexpected) == false)
    #expect(await clipboard.paste(to: target, frontmost: { target + 1 }, post: unexpected) == false)
    board.clearContents()
    #expect(await clipboard.paste(to: target, frontmost: { target }, post: unexpected) == false)
}

@Test func warnOncePerAccessibilityLoss() throws {
    let suite = UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let access = PasteAccess(defaults: defaults)
    #expect(access.shouldWarn(trusted: false) == false)
    #expect(access.shouldWarn(trusted: false, pasting: true) == true)
    #expect(access.shouldWarn(trusted: false, pasting: true) == false)
    #expect(access.shouldWarn(trusted: true) == false)
    #expect(access.shouldWarn(trusted: true) == false)
    #expect(access.trusted)
    #expect(access.shouldWarn(trusted: false) == true)
    #expect(!access.trusted)
    #expect(access.shouldWarn(trusted: false) == false)
    #expect(access.shouldWarn(trusted: true) == false)
    let relaunched = PasteAccess(defaults: defaults)
    #expect(relaunched.shouldWarn(trusted: false) == true)
}

@MainActor @Test func autoPasteOpensPrivacySettingsOnlyWhenNeeded() {
    var opened: URL?
    PasteAccess.enable(request: { true }, open: { opened = $0 })
    #expect(opened == nil)
    PasteAccess.enable(request: { false }, open: { opened = $0 })
    #expect(opened?.absoluteString == "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")
    #expect(PasteAccess.instructions.contains("⌘V"))
}
