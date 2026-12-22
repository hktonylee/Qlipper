import AppKit
import Carbon.HIToolbox
import CryptoKit
import SQLite3
import Testing
@testable import Qlipper

@Test func passwordFilter() {
    for value in ["aZ3!bX6?", "b9M!tQ6@s8Lv", "J5FqwY0n9Xo7Ap3D"] {
        #expect(PasswordFilter.matches(value))
    }
    for value in ["", "xA1!", "aA1aA1aA1aA1", "Hello world 123!", "ordinary", "météo12AB!",
                  "https://Host.com/r9D3qY", "/Users/Ali/Documents2026", String(repeating: "A3x?", count: 65)] {
        #expect(!PasswordFilter.matches(value))
    }
}

@Test func retentionPreferences() throws {
    let suite = UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    #expect(Retention.parse(count: "", days: "") == Retention())
    #expect(Retention.parse(count: "25", days: "4") == Retention(count: 25, days: 4))
    #expect(Retention.parse(count: "0", days: "") == nil)
    #expect(Retention.parse(count: "-1", days: "") == nil)
    #expect(Retention.parse(count: "", days: "1.5") == nil)
    let unlimited = Retention(defaults: defaults)
    #expect(unlimited == Retention())
    #expect(!PasswordFilter.shouldSkip("aZ3!bX6?", defaults: defaults))
    defaults.set(true, forKey: "filterPasswords")
    #expect(PasswordFilter.shouldSkip("aZ3!bX6?", defaults: defaults))
    #expect(!PasswordFilter.shouldSkip("ordinary text", defaults: defaults))
    let both = Retention(count: 50, days: 3)
    #expect(both.requiresConfirmation(over: unlimited))
    #expect(Retention(days: 2).requiresConfirmation(over: both))
    #expect(Retention(count: 10).requiresConfirmation(over: both))
    #expect(!Retention(count: 51, days: 3).requiresConfirmation(over: both))
    #expect(!unlimited.requiresConfirmation(over: both))
    both.save(to: defaults)
    #expect(Retention(defaults: defaults) == both)
    unlimited.save(to: defaults)
    #expect(Retention(defaults: defaults) == unlimited)
}

@Test func pruneExistingAndNewClips() async throws {
    let start = Date(timeIntervalSince1970: 1000000)
    let store = try History(path: ":memory:", key: SymmetricKey(size: .bits256))
    for i in 0...3 { try await store.append("clip \(i)", now: start.addingTimeInterval(Double(i))) }
    try await store.apply(Retention(count: 2, days: 1), now: start.addingTimeInterval(10))
    #expect(try await store.page(matching: "").map(\.text) == ["clip 3", "clip 2"])
    try await store.append("new", now: start.addingTimeInterval(60))
    #expect(try await store.page(matching: "").map(\.text) == ["new", "clip 3"])
    try await store.expire(now: start.addingTimeInterval(86403))
    #expect(try await store.page(matching: "").map(\.text) == ["new"])
    try await store.apply(Retention(), now: start.addingTimeInterval(86404))
    try await store.expire(now: start.addingTimeInterval(90000))
    #expect(try await store.page(matching: "").count == 1)
}

@Test func legacyClipsAgeFromMigration() async throws {
    let path = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString).path
    defer { try? FileManager.default.removeItem(atPath: path) }
    let key = SymmetricKey(size: .bits256)
    let box = try #require(try AES.GCM.seal(Data("legacy".utf8), using: key).combined)
    let hex = box.map { String(format: "%02x", $0) }.joined()
    var db: OpaquePointer?
    try #require(sqlite3_open(path, &db) == SQLITE_OK)
    let sql = "CREATE TABLE clips (id INTEGER PRIMARY KEY, box BLOB NOT NULL); INSERT INTO clips(box) VALUES (X'\(hex)')"
    let status = sqlite3_exec(db, sql, nil, nil, nil)
    sqlite3_close(db)
    try #require(status == SQLITE_OK)
    let start = Date(timeIntervalSince1970: 1000000)
    let store = try History(path: path, key: key, now: start)
    #expect(try await store.page(matching: "").first?.text == "legacy")
    try await store.append("fresh", now: start.addingTimeInterval(100))
    let reopened = try History(path: path, key: key, retention: Retention(days: 1),
                               now: start.addingTimeInterval(86400))
    #expect(try await reopened.page(matching: "").map(\.text) == ["fresh"])
}

@MainActor @Test func shortcutRecording() throws {
    _ = NSApplication.shared
    let suite = UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    #expect(Shortcut.load(from: defaults).title == "⇧⌘V")
    let store = try History(path: ":memory:", key: SymmetricKey(size: .bits256))
    var available = true
    let window = SettingsWindow(history: store, exclusions: ExclusionSettings(defaults: defaults),
                                access: PasteAccess(defaults: defaults), defaults: defaults) { _ in available }
    defer { window.close() }
    func event(_ code: Int, _ flags: NSEvent.ModifierFlags) throws -> NSEvent {
        try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0,
            windowNumber: window.windowNumber, context: nil, characters: "v", charactersIgnoringModifiers: "v",
            isARepeat: false, keyCode: UInt16(code)))
    }
    #expect(Shortcut.from(try event(kVK_ANSI_V, [.shift])) == nil)
    let space = try event(kVK_Space, [.control, .option])
    #expect(Shortcut.from(space)?.title == "⌃⌥Space")
    var saved: Shortcut?
    window.onRecord = { saved = $0 }
    window.sendEvent(try event(kVK_ANSI_V, [.option, .command]))
    let shortcut = try #require(saved)
    #expect(shortcut.title == "⌥⌘V")
    #expect(Shortcut.load(from: defaults) == shortcut)
    window.onRecord = { saved = $0 }
    window.sendEvent(try event(kVK_Escape, []))
    #expect(saved == nil)
    #expect(Shortcut.load(from: defaults) == shortcut)
    available = false
    window.onRecord = { saved = $0 }
    window.sendEvent(space)
    #expect(saved == nil)
    #expect(Shortcut.load(from: defaults) == shortcut)
    let sheet = try #require(window.attachedSheet)
    window.endSheet(sheet)
}
