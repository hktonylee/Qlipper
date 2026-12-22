import SwiftUI
import Carbon.HIToolbox

@MainActor
final class SettingsWindow: NSWindow {
    private let register: (Shortcut) -> Bool
    private let defaults: UserDefaults

    init(history: History, exclusions: ExclusionSettings, access: PasteAccess,
         defaults: UserDefaults = .standard,
         register: @escaping (Shortcut) -> Bool) {
        self.register = register
        self.defaults = defaults
        super.init(contentRect: NSRect(x: 0, y: 0, width: 470, height: 560),
                   styleMask: [.titled, .closable], backing: .buffered, defer: false)
        title = "Qlipper Settings"
        isReleasedWhenClosed = false
        contentView = NSHostingView(rootView: SettingsView(exclusions: exclusions, history: history, access: access,
            defaults: defaults, recorder: self))
        center()
    }

    var onRecord: ((Shortcut?) -> Void)?

    override func resignKey() {
        onRecord?(nil)
        onRecord = nil
        super.resignKey()
    }

    override func sendEvent(_ event: NSEvent) {
        guard event.type == .keyDown, let callback = onRecord else {
            super.sendEvent(event)
            return
        }
        if event.keyCode == kVK_Escape {
            onRecord = nil
            callback(nil)
        } else if let shortcut = Shortcut.from(event) {
            onRecord = nil
            if register(shortcut) {
                shortcut.save(to: defaults)
                callback(shortcut)
            } else {
                callback(nil)
                let alert = NSAlert()
                alert.messageText = "Shortcut unavailable. Choose another combination."
                alert.beginSheetModal(for: self)
            }
        } else {
            NSSound.beep()
        }
    }
}

private struct SettingsView: View {
    // Command Line Tools ship the State property wrapper but omit the SDK 27 macro plugin.
    private typealias ViewState<Value> = SwiftUI.State<Value>

    @ObservedObject var exclusions: ExclusionSettings
    let access: PasteAccess
    let history: History
    let defaults: UserDefaults
    weak var recorder: SettingsWindow?
    @AppStorage private var filter: Bool
    @AppStorage private var movePastedToTop: Bool
    @AppStorage private var imageRowHeight: Double
    @ViewState private var shortcut: Shortcut
    @ViewState private var recording = false
    @ViewState private var count: String
    @ViewState private var days: String
    @ViewState private var saved: Retention
    @ViewState private var confirm = false
    @ViewState private var failed = false
    @ViewState private var saving = false

    init(exclusions: ExclusionSettings, history: History, access: PasteAccess,
         defaults: UserDefaults, recorder: SettingsWindow) {
        self.exclusions = exclusions
        self.access = access
        self.history = history
        self.defaults = defaults
        self.recorder = recorder
        _filter = AppStorage(wrappedValue: false, "filterPasswords", store: defaults)
        _movePastedToTop = AppStorage(wrappedValue: false, "movePastedToTop", store: defaults)
        _imageRowHeight = AppStorage(wrappedValue: Picker.imageRowHeights.lowerBound, "maxImageRowHeight", store: defaults)
        _shortcut = State(initialValue: Shortcut.load(from: defaults))
        let policy = Retention(defaults: defaults)
        _saved = State(initialValue: policy)
        _count = State(initialValue: policy.count.map(String.init) ?? "")
        _days = State(initialValue: policy.days.map(String.init) ?? "")
    }

    private var draft: Retention? { Retention.parse(count: count, days: days) }

    var body: some View {
        Form {
            if !access.trusted {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                    VStack(alignment: .leading, spacing: 5) {
                        Text("Permission required for auto-paste").fontWeight(.semibold)
                        Text(PasteAccess.instructions).fixedSize(horizontal: false, vertical: true)
                        Button("Enable Auto-Paste…") { PasteAccess.enable() }
                            .padding(.top, 5)
                    }
                }
                .listRowBackground(Color.orange.opacity(0.1))
            }

            Section {
                LabeledContent("Open history") {
                    Button(recording ? "Press shortcut…" : shortcut.title) {
                        recording.toggle()
                        recorder?.onRecord = recording ? { value in
                            if let value { shortcut = value }
                            recording = false
                        } : nil
                    }
                }
                if recording {
                    Text("Include ⌘, ⌥ or ⌃. Press Esc to cancel.").font(.callout)
                }
            } header: { Text("Global Shortcut") }

            Section {
                Toggle("Skip likely passwords", isOn: $filter)
                Text("Checks character entropy. May skip random IDs or miss passphrases.")
                    .font(.callout).foregroundStyle(.secondary)
            } header: { Text("Clipboard Privacy") }

            Section {
                Toggle("Move pasted clips to the top", isOn: $movePastedToTop)
                LabeledContent("Maximum image row height") {
                    Text("\(Int(imageRowHeight.rounded())) pt").monospacedDigit()
                    Slider(value: $imageRowHeight, in: Picker.imageRowHeights) {
                        Text("Maximum image row height")
                    }.labelsHidden().frame(width: 120)
                }
                LabeledContent("Maximum clips") {
                    TextField("", text: $count, prompt: Text("Unlimited"))
                        .labelsHidden().multilineTextAlignment(.trailing).frame(width: 120)
                }
                LabeledContent("Expire after (days)") {
                    TextField("", text: $days, prompt: Text("Never"))
                        .labelsHidden().multilineTextAlignment(.trailing).frame(width: 120)
                }
                HStack {
                    Text(draft == nil ? "Enter positive whole numbers." : "Leave blank to keep everything.")
                        .font(.callout).foregroundStyle(.secondary)
                    Spacer()
                    Button("Apply") {
                        guard let draft else { return }
                        if draft.requiresConfirmation(over: saved) { confirm = true }
                        else { apply(draft) }
                    }.disabled(draft == nil || draft == saved)
                }
            } header: { Text("History") }
            .disabled(saving)
            .alert("Delete clips outside these limits?", isPresented: $confirm) {
                Button("Cancel", role: .cancel) {}
                Button("Apply and Delete", role: .destructive) {
                    if let draft { apply(draft) }
                }
            } message: {
                Text("Limits apply to existing and future clips. Deletion is permanent. Older clips without dates are counted from the first launch of this version.")
            }
            .alert("Couldn’t update history limits.", isPresented: $failed) {}

            Section {
                ForEach(exclusions.apps.sorted(), id: \.self) { id in
                    let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id)
                    HStack {
                        if let url {
                            Image(nsImage: NSWorkspace.shared.icon(forFile: url.path))
                                .resizable().frame(width: 22, height: 22)
                        }
                        Text(url.map { FileManager.default.displayName(atPath: $0.path) } ?? id)
                            .lineLimit(1).help(id)
                        Spacer()
                        Button { exclusions.removeApp(id) } label: {
                            Image(systemName: "minus.circle")
                        }.buttonStyle(.borderless).help("Remove from exclusions")
                    }
                }
                Button("Add App…") { exclusions.chooseApp() }
            } header: { Text("Excluded Apps") }
        }
        .formStyle(.grouped)
        .frame(width: 470, height: 560)
    }

    private func apply(_ policy: Retention) {
        saving = true
        Task {
            defer { saving = false }
            do {
                try await history.apply(policy)
                policy.save(to: defaults)
                saved = policy
            } catch {
                failed = true
            }
        }
    }
}
