import AppKit
import Carbon.HIToolbox

@MainActor
final class App: NSObject, NSApplicationDelegate {
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let exclusions = ExclusionSettings()
    private var clipboard = Clipboard(.general)
    private let historyLock = HistoryLock()
    private var pasteTarget: pid_t?
    private var access = PasteAccess()
    private var picker: Picker?
    private var settings: SettingsWindow?
    private let showItem = NSMenuItem(title: "Open History", action: #selector(show), keyEquivalent: "")
    private var hotKey: EventHotKeyRef?
    private var history: History?

    func applicationDidFinishLaunching(_ notification: Notification) {
        let icon = NSImage(named: "PaperclipTemplate") ?? NSImage(systemSymbolName: "paperclip", accessibilityDescription: nil)
        icon?.isTemplate = true
        icon?.accessibilityDescription = "Qlipper"
        item.button?.image = icon
        let menu = NSMenu()
        menu.addItem(showItem)
        showItem.target = self
        menu.addItem(withTitle: "Enable Auto-Paste…", action: #selector(enablePaste), keyEquivalent: "").target = self
        clipboard.excludedApps = exclusions.apps
        exclusions.onChange = { [weak self] apps in self?.clipboard.excludedApps = apps }
        menu.addItem(withTitle: "Settings…", action: #selector(openSettings), keyEquivalent: ",").target = self
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit Qlipper", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        item.menu = menu

        do {
            let directory = URL.applicationSupportDirectory.appending(path: "Qlipper")
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
            let path = directory.appending(path: "history.sqlite").path
            let key = try historyKey(createIfMissing: !FileManager.default.fileExists(atPath: path))
            let history = try History(path: path, key: key, retention: Retention(defaults: .standard))
            self.history = history
            picker = Picker(history: history) { [weak self] clip in
                guard let self else { return }
                let target = pasteTarget
                let change = clipboard.board.changeCount
                Task {
                    guard let content = try? await history.content(for: clip),
                          clipboard.board.changeCount == change, clipboard.write(content) else {
                        warn("Couldn’t copy this entry.")
                        return
                    }
                    guard let target, checkAccess(pasting: true) else { return }
                    await clipboard.paste(to: target)
                }
            }
        } catch {
            warn("Couldn’t open history. Check Keychain and folder access.")
            NSApp.terminate(nil)
            return
        }

        var type = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let handler = InstallEventHandler(GetApplicationEventTarget(), { _, _, _ in
            MainActor.assumeIsolated { (NSApp.delegate as? App)?.show() }
            return noErr
        }, 1, &type, nil, nil)
        let shortcut = Shortcut.load(from: .standard)
        if handler != noErr || !register(shortcut) {
            warn("\(shortcut.title) unavailable. Open history from the menu bar.")
        }
        Timer.scheduledTimer(timeInterval: 60, target: self, selector: #selector(expireHistory),
                             userInfo: nil, repeats: true)
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(appDeactivated),
            name: NSWorkspace.didDeactivateApplicationNotification, object: nil)
        Timer.scheduledTimer(timeInterval: 0.3, target: self, selector: #selector(checkClipboard),
                             userInfo: nil, repeats: true)
        Task { _ = await historyLock.unlock() }
    }

    private func register(_ shortcut: Shortcut) -> Bool {
        if hotKey != nil && shortcut == Shortcut.load(from: .standard) { return true }
        var replacement: EventHotKeyRef?
        let id = EventHotKeyID(signature: 0x514C4950, id: 1)
        guard RegisterEventHotKey(shortcut.code, shortcut.modifiers, id,
                                  GetApplicationEventTarget(), 0, &replacement) == noErr else { return false }
        if let hotKey { UnregisterEventHotKey(hotKey) }
        hotKey = replacement
        showItem.title = "Open History   \(shortcut.title)"
        return true
    }

    @objc private func openSettings() {
        Task {
            guard await historyLock.unlock(), let history else { return }
            if settings == nil {
                settings = SettingsWindow(history: history, exclusions: exclusions) { [weak self] in
                    self?.register($0) ?? false
                }
            }
            NSApp.activate(ignoringOtherApps: true)
            settings?.makeKeyAndOrderFront(nil)
        }
    }

    @objc private func expireHistory() {
        Task {
            do { try await history?.expire() }
            catch { warn("Couldn’t expire history. Check disk space and permissions.") }
        }
    }

    @objc private func appDeactivated(_ notification: Notification) {
        // A copy followed by a quick app switch can fall between polls.
        guard let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
              let id = app.bundleIdentifier else { return }
        clipboard.appDeactivated(id)
    }

    @objc private func checkClipboard() {
        _ = checkAccess()
        guard let content = clipboard.readChange(frontmost: NSWorkspace.shared.frontmostApplication?.bundleIdentifier),
              let history else { return }
        let text = content.title
        if PasswordFilter.shouldSkip(text) { return }
        Task {
            do { try await history.append(content) }
            catch { warn("Couldn’t save clipboard contents. Check disk space and permissions.") }
        }
    }

    @objc private func show() {
        Task {
            guard await historyLock.unlock(), let picker else { return }
            if !picker.isVisible {
                pasteTarget = NSWorkspace.shared.frontmostApplication?.processIdentifier
            }
            picker.show()
        }
    }

    private func checkAccess(pasting: Bool = false) -> Bool {
        let trusted = AXIsProcessTrusted()
        if access.shouldWarn(trusted: trusted, pasting: pasting) {
            let alert = NSAlert()
            alert.messageText = "Qlipper needs Accessibility access to paste."
            alert.informativeText = "Enable Qlipper in Privacy & Security → Accessibility. Until then, select an entry and press ⌘V to paste it."
            alert.addButton(withTitle: "Open Settings")
            alert.addButton(withTitle: "Later")
            if alert.runModal() == .alertFirstButtonReturn { enablePaste() }
        }
        return trusted
    }

    @objc private func enablePaste() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
    }

    private func warn(_ message: String) {
        let alert = NSAlert()
        alert.messageText = message
        alert.runModal()
    }
}

let application = NSApplication.shared
let delegate = App()
application.delegate = delegate
application.setActivationPolicy(.accessory)
application.run()
