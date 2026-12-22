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
    private var hotKey: EventHotKeyRef?
    private var history: History?

    func applicationDidFinishLaunching(_ notification: Notification) {
        let icon = NSImage(named: "PaperclipTemplate") ?? NSImage(systemSymbolName: "paperclip", accessibilityDescription: nil)
        icon?.isTemplate = true
        icon?.accessibilityDescription = "Qlipper"
        item.button?.image = icon
        let menu = NSMenu()
        let showItem = menu.addItem(withTitle: "Open History   ⇧⌘V", action: #selector(show), keyEquivalent: "")
        showItem.target = self
        menu.addItem(withTitle: "Enable Auto-Paste…", action: #selector(enablePaste), keyEquivalent: "").target = self
        clipboard.excludedApps = exclusions.apps
        exclusions.onChange = { [weak self] apps in self?.clipboard.excludedApps = apps }
        exclusions.addSettings(to: menu)
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit Qlipper", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        item.menu = menu

        do {
            let directory = URL.applicationSupportDirectory.appending(path: "Qlipper")
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
            let path = directory.appending(path: "history.sqlite").path
            let key = try historyKey(createIfMissing: !FileManager.default.fileExists(atPath: path))
            let history = try History(path: path, key: key)
            self.history = history
            picker = Picker(history: history) { [weak self] text in
                guard let self else { return }
                guard clipboard.write(text) else {
                    warn("Couldn’t copy this entry.")
                    return
                }
                guard let target = pasteTarget else { return }
                guard checkAccess(pasting: true) else { return }
                Task { [clipboard] in await clipboard.paste(to: target) }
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
        let id = EventHotKeyID(signature: 0x514C4950, id: 1)
        if handler != noErr || RegisterEventHotKey(UInt32(kVK_ANSI_V), UInt32(cmdKey | shiftKey), id,
                                                   GetApplicationEventTarget(), 0, &hotKey) != noErr {
            showItem.title = "Open History"
            warn("⇧⌘V unavailable. Open history from the menu bar.")
        }
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(appDeactivated),
            name: NSWorkspace.didDeactivateApplicationNotification, object: nil)
        Timer.scheduledTimer(timeInterval: 0.3, target: self, selector: #selector(checkClipboard),
                             userInfo: nil, repeats: true)
        Task { _ = await historyLock.unlock() }
    }

    @objc private func appDeactivated(_ notification: Notification) {
        // A copy followed by a quick app switch can fall between polls.
        guard let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
              let id = app.bundleIdentifier else { return }
        clipboard.appDeactivated(id)
    }

    @objc private func checkClipboard() {
        _ = checkAccess()
        guard let text = clipboard.readChange(frontmost: NSWorkspace.shared.frontmostApplication?.bundleIdentifier),
              let history else { return }
        Task {
            do { try await history.append(text) }
            catch { warn("Couldn’t save clipboard text. Check disk space and permissions.") }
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
