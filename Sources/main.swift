import AppKit
import ServiceManagement
import SwiftUI

// MARK: - DDC via m1ddc

let m1ddcPath = "/opt/homebrew/bin/m1ddc"

@discardableResult
func runM1ddc(_ args: [String]) -> String {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: m1ddcPath)
    process.arguments = args
    let pipe = Pipe()
    process.standardOutput = pipe
    process.standardError = pipe
    do { try process.run() } catch { return "" }
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    return String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
}

// MARK: - Night Shift via private CoreBrightness framework

enum NightShift {
    private static let client: NSObject? = {
        guard let bundle = Bundle(path: "/System/Library/PrivateFrameworks/CoreBrightness.framework"),
              bundle.load(),
              let cls = NSClassFromString("CBBlueLightClient") as? NSObject.Type
        else { return nil }
        return cls.init()
    }()

    private typealias SetBool = @convention(c) (AnyObject, Selector, Bool) -> Bool
    private typealias SetFloat = @convention(c) (AnyObject, Selector, Float, Bool) -> Bool
    private typealias GetFloat = @convention(c) (AnyObject, Selector, UnsafeMutablePointer<Float>) -> Bool
    private typealias GetStatus = @convention(c) (AnyObject, Selector, UnsafeMutableRawPointer) -> Bool

    private static func imp<T>(_ name: String, as _: T.Type) -> (NSObject, Selector, T)? {
        guard let client else { return nil }
        let sel = NSSelectorFromString(name)
        guard client.responds(to: sel) else { return nil }
        return (client, sel, unsafeBitCast(client.method(for: sel), to: T.self))
    }

    static var isAvailable: Bool { client != nil }

    static func setEnabled(_ on: Bool) {
        guard let (c, sel, fn) = imp("setEnabled:", as: SetBool.self) else { return }
        _ = fn(c, sel, on)
    }

    static func setStrength(_ value: Float) {
        guard let (c, sel, fn) = imp("setStrength:commit:", as: SetFloat.self) else { return }
        _ = fn(c, sel, value, true)
    }

    static func strength() -> Float {
        guard let (c, sel, fn) = imp("getStrength:", as: GetFloat.self) else { return 0.5 }
        var value: Float = 0.5
        _ = fn(c, sel, &value)
        return value
    }

    static func isEnabled() -> Bool {
        guard let (c, sel, fn) = imp("getBlueLightStatus:", as: GetStatus.self) else { return false }
        // StatusData layout: { BOOL active; BOOL enabled; ... }
        let buffer = UnsafeMutableRawPointer.allocate(byteCount: 64, alignment: 8)
        defer { buffer.deallocate() }
        buffer.initializeMemory(as: UInt8.self, repeating: 0, count: 64)
        guard fn(c, sel, buffer) else { return false }
        return buffer.load(fromByteOffset: 1, as: Bool.self)
    }
}

// MARK: - Display power via private CoreGraphics API

enum DisplayPower {
    private typealias ConfigureEnabled = @convention(c) (CGDisplayConfigRef?, CGDirectDisplayID, Bool) -> CGError

    private static let configure: ConfigureEnabled? = {
        guard let handle = dlopen(nil, RTLD_NOW),
              let symbol = dlsym(handle, "CGSConfigureDisplayEnabled")
        else { return nil }
        return unsafeBitCast(symbol, to: ConfigureEnabled.self)
    }()

    static var isAvailable: Bool { configure != nil }

    /// Software-disconnects (`on == false`) or reconnects a display until reboot/replug.
    static func setEnabled(id: CGDirectDisplayID, on: Bool) -> Bool {
        guard let configure else { return false }
        var config: CGDisplayConfigRef?
        guard CGBeginDisplayConfiguration(&config) == .success else { return false }
        guard configure(config, id, on) == .success else {
            CGCancelDisplayConfiguration(config)
            return false
        }
        return CGCompleteDisplayConfiguration(config, .forSession) == .success
    }

    static func activeDisplayIDs() -> [CGDirectDisplayID] {
        var count: UInt32 = 0
        guard CGGetActiveDisplayList(0, nil, &count) == .success, count > 0 else { return [] }
        var ids = [CGDirectDisplayID](repeating: 0, count: Int(count))
        guard CGGetActiveDisplayList(count, &ids, &count) == .success else { return [] }
        return Array(ids.prefix(Int(count)))
    }

    static func uuid(for id: CGDirectDisplayID) -> String? {
        guard let cfUUID = CGDisplayCreateUUIDFromDisplayID(id)?.takeRetainedValue(),
              let string = CFUUIDCreateString(nil, cfUUID)
        else { return nil }
        return (string as String).uppercased()
    }

    /// Matches an m1ddc monitor to an active display by UUID, falling back to the screen name.
    @MainActor
    static func displayID(uuid: String?, name: String, excluding taken: Set<CGDirectDisplayID>) -> CGDirectDisplayID? {
        let active = activeDisplayIDs().filter { !taken.contains($0) }
        if let uuid = uuid?.uppercased(), let match = active.first(where: { self.uuid(for: $0) == uuid }) {
            return match
        }
        return NSScreen.screens
            .filter { $0.localizedName == name }
            .compactMap { ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value }
            .first { active.contains($0) }
    }
}

// MARK: - State

struct Monitor: Identifiable {
    let id: Int
    let name: String
    var brightness: Double
    var uuid: String?
    var displayID: CGDirectDisplayID?
}

/// A display that was software-disconnected; remembered because it vanishes from m1ddc and CG lists.
struct DisconnectedDisplay: Identifiable, Codable, Equatable {
    let id: UInt32
    let uuid: String?
    let name: String
}

struct DisplayMode: Identifiable, Codable, Equatable {
    var id = UUID()
    var name: String
    var icon: String
    /// Brightness per monitor, keyed by monitor name.
    var brightness: [String: Double]
    /// Fallback for monitors not in `brightness` (used by built-in presets).
    var defaultBrightness: Double?
    var nightShift: Bool
    var nightShiftStrength: Double

    static let presets: [DisplayMode] = [
        DisplayMode(name: "Kerja", icon: "laptopcomputer", brightness: [:], defaultBrightness: 70,
                    nightShift: false, nightShiftStrength: 0.5),
        DisplayMode(name: "Baca/Malam", icon: "book.fill", brightness: [:], defaultBrightness: 25,
                    nightShift: true, nightShiftStrength: 0.5),
        DisplayMode(name: "Tidur", icon: "moon.zzz.fill", brightness: [:], defaultBrightness: 5,
                    nightShift: true, nightShiftStrength: 1),
        DisplayMode(name: "Movie", icon: "film.fill", brightness: [:], defaultBrightness: 40,
                    nightShift: false, nightShiftStrength: 0.5),
    ]
}

@MainActor
final class Store: ObservableObject {
    @Published var monitors: [Monitor] = []
    @Published var nightShiftOn = false
    @Published var nightShiftStrength: Double = 1
    @Published var loading = false
    @Published var activeDisplayCount = 0
    @Published var disconnected: [DisconnectedDisplay] = [] {
        didSet { saveDisconnected() }
    }
    @Published var modes: [DisplayMode] = [] {
        didSet { saveModes() }
    }

    private let queue = DispatchQueue(label: "monitor-bar.ddc")
    private let modesKey = "modes"
    private let seenPresetsKey = "seenPresets"
    private let disconnectedKey = "disconnected"

    init() {
        let defaults = UserDefaults.standard
        if let data = defaults.data(forKey: disconnectedKey),
           let saved = try? JSONDecoder().decode([DisconnectedDisplay].self, from: data) {
            disconnected = saved
        }
        pruneDisconnected()
        NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
        guard let data = defaults.data(forKey: modesKey),
              let saved = try? JSONDecoder().decode([DisplayMode].self, from: data)
        else {
            modes = DisplayMode.presets
            defaults.set(DisplayMode.presets.map(\.name), forKey: seenPresetsKey)
            return
        }
        // Append presets added in newer versions, without reviving ones the user deleted.
        let seen = Set(defaults.stringArray(forKey: seenPresetsKey) ?? ["Kerja", "Tidur", "Movie"])
        let newPresets = DisplayMode.presets.filter { !seen.contains($0.name) }
        modes = saved + newPresets
        defaults.set(DisplayMode.presets.map(\.name), forKey: seenPresetsKey)
        if !newPresets.isEmpty { saveModes() }
    }

    private func saveModes() {
        guard let data = try? JSONEncoder().encode(modes) else { return }
        UserDefaults.standard.set(data, forKey: modesKey)
    }

    private func saveDisconnected() {
        guard let data = try? JSONEncoder().encode(disconnected) else { return }
        UserDefaults.standard.set(data, forKey: disconnectedKey)
    }

    /// Drops remembered displays that are active again (reboot/replug resets `.forSession`).
    private func pruneDisconnected() {
        let active = DisplayPower.activeDisplayIDs()
        let activeUUIDs = Set(active.compactMap(DisplayPower.uuid(for:)))
        let kept = disconnected.filter { entry in
            if let uuid = entry.uuid { return !activeUUIDs.contains(uuid) }
            return !active.contains(entry.id)
        }
        if kept.count != disconnected.count { disconnected = kept }
        activeDisplayCount = active.count
    }

    func refresh() {
        loading = true
        nightShiftOn = NightShift.isEnabled()
        nightShiftStrength = Double(NightShift.strength())
        queue.async {
            let found = Self.listMonitors()
            DispatchQueue.main.async {
                var taken = Set<CGDirectDisplayID>()
                self.monitors = found.map { monitor in
                    var monitor = monitor
                    monitor.displayID = DisplayPower.displayID(uuid: monitor.uuid, name: monitor.name, excluding: taken)
                    if let id = monitor.displayID { taken.insert(id) }
                    return monitor
                }
                self.pruneDisconnected()
                self.loading = false
            }
        }
    }

    // MARK: Display power

    /// Never allows the last active display to be turned off.
    var canDisconnect: Bool { DisplayPower.isAvailable && activeDisplayCount > 1 }

    func disconnect(_ monitor: Monitor) {
        guard let displayID = monitor.displayID,
              DisplayPower.activeDisplayIDs().count > 1,
              DisplayPower.setEnabled(id: displayID, on: false)
        else { return }
        disconnected.append(DisconnectedDisplay(id: displayID, uuid: monitor.uuid, name: monitor.name))
        monitors.removeAll { $0.id == monitor.id }
        activeDisplayCount = DisplayPower.activeDisplayIDs().count
        scheduleRefresh()
    }

    func reconnect(_ display: DisconnectedDisplay) {
        // Drop the entry even on failure: a stale ID (display unplugged, IDs reassigned)
        // would otherwise stick forever; a replug brings the display back anyway.
        _ = DisplayPower.setEnabled(id: display.id, on: true)
        disconnected.removeAll { $0.id == display.id }
        activeDisplayCount = DisplayPower.activeDisplayIDs().count
        scheduleRefresh()
    }

    /// m1ddc indices and NSScreen lag behind a display reconfiguration.
    private func scheduleRefresh() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { self.refresh() }
    }

    // Parses lines like "[1] Mi Monitor (UUID)".
    nonisolated private static func listMonitors() -> [Monitor] {
        runM1ddc(["display", "list"]).split(separator: "\n").compactMap { line in
            guard line.hasPrefix("["),
                  let close = line.firstIndex(of: "]"),
                  let id = Int(line[line.index(after: line.startIndex)..<close])
            else { return nil }
            var name = line[line.index(after: close)...].trimmingCharacters(in: .whitespaces)
            var uuid: String?
            if let paren = name.lastIndex(of: "(") {
                uuid = name[name.index(after: paren)...].trimmingCharacters(in: CharacterSet(charactersIn: ") "))
                name = String(name[..<paren]).trimmingCharacters(in: .whitespaces)
            }
            let value = Double(runM1ddc(["display", "\(id)", "get", "luminance"])) ?? 50
            return Monitor(id: id, name: name, brightness: value, uuid: uuid)
        }
    }

    func applyBrightness(_ monitor: Monitor) {
        let args = ["display", "\(monitor.id)", "set", "luminance", "\(Int(monitor.brightness.rounded()))"]
        queue.async { runM1ddc(args) }
    }

    func setNightShift(_ on: Bool) {
        nightShiftOn = on
        NightShift.setEnabled(on)
        if on { NightShift.setStrength(Float(nightShiftStrength)) }
    }

    func applyNightShiftStrength() {
        NightShift.setStrength(Float(nightShiftStrength))
    }

    // MARK: Modes

    func apply(_ mode: DisplayMode) {
        // `monitors` only holds connected displays, so disconnected ones are skipped (no DDC to them).
        for index in monitors.indices {
            guard let value = mode.brightness[monitors[index].name] ?? mode.defaultBrightness else { continue }
            monitors[index].brightness = value
            applyBrightness(monitors[index])
        }
        nightShiftStrength = mode.nightShiftStrength
        setNightShift(mode.nightShift)
    }

    private func currentSettings(into mode: inout DisplayMode) {
        mode.brightness = Dictionary(monitors.map { ($0.name, $0.brightness) }, uniquingKeysWith: { first, _ in first })
        mode.defaultBrightness = nil
        mode.nightShift = nightShiftOn
        mode.nightShiftStrength = nightShiftStrength
    }

    func saveCurrent(as name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return }
        var mode = DisplayMode(name: trimmed, icon: nightShiftOn ? "moon.fill" : "star.fill",
                               brightness: [:], nightShift: false, nightShiftStrength: 0.5)
        currentSettings(into: &mode)
        modes.append(mode)
    }

    func overwrite(_ mode: DisplayMode) {
        guard let index = modes.firstIndex(where: { $0.id == mode.id }) else { return }
        currentSettings(into: &modes[index])
    }

    func delete(_ mode: DisplayMode) {
        modes.removeAll { $0.id == mode.id }
    }

    func resetModes() {
        modes = DisplayMode.presets
    }
}

// MARK: - UI

struct ModesView: View {
    @ObservedObject var store: Store
    @State private var editing = false
    @State private var naming = false
    @State private var newName = ""
    @FocusState private var nameFocused: Bool

    private let columns = [GridItem(.flexible()), GridItem(.flexible())]

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Mode").font(.headline)
                Spacer()
                Button { editing.toggle() } label: {
                    Image(systemName: editing ? "checkmark.circle.fill" : "pencil")
                }
                .buttonStyle(.borderless)
                .help(editing ? "Selesai" : "Kelola mode")
            }

            if editing {
                ForEach(store.modes) { mode in
                    HStack {
                        Label(mode.name, systemImage: mode.icon)
                        Spacer()
                        Button { store.overwrite(mode) } label: {
                            Image(systemName: "arrow.triangle.2.circlepath")
                        }
                        .help("Timpa dengan setelan sekarang")
                        Button(role: .destructive) { store.delete(mode) } label: {
                            Image(systemName: "trash")
                        }
                        .help("Hapus")
                    }
                    .buttonStyle(.borderless)
                }
                Button("Kembalikan mode bawaan") { store.resetModes() }
                    .buttonStyle(.borderless)
                    .font(.caption)
            } else {
                if store.modes.isEmpty {
                    Text("Belum ada mode").foregroundStyle(.secondary)
                }
                LazyVGrid(columns: columns, spacing: 8) {
                    ForEach(store.modes) { mode in
                        Button { store.apply(mode) } label: {
                            Label(mode.name, systemImage: mode.icon)
                                .lineLimit(1)
                                .frame(maxWidth: .infinity)
                        }
                        .controlSize(.large)
                    }
                }
            }

            if naming {
                HStack {
                    TextField("Nama mode", text: $newName)
                        .textFieldStyle(.roundedBorder)
                        .focused($nameFocused)
                        .onSubmit(saveNew)
                    Button("Simpan", action: saveNew)
                        .disabled(newName.trimmingCharacters(in: .whitespaces).isEmpty)
                    Button { naming = false } label: { Image(systemName: "xmark") }
                        .buttonStyle(.borderless)
                }
            } else {
                Button {
                    // Menu bar apps are not active by default; activate so the text field gets keystrokes.
                    NSApp.activate(ignoringOtherApps: true)
                    newName = ""
                    naming = true
                    nameFocused = true
                } label: {
                    Label("Simpan setelan sekarang sebagai mode", systemImage: "plus.circle")
                }
                .buttonStyle(.borderless)
            }
        }
    }

    private func saveNew() {
        store.saveCurrent(as: newName)
        naming = false
        newName = ""
    }
}

struct ContentView: View {
    @ObservedObject var store: Store
    @State private var launchAtLogin = SMAppService.mainApp.status == .enabled

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            ModesView(store: store)

            Divider()

            if !FileManager.default.isExecutableFile(atPath: m1ddcPath) {
                VStack(alignment: .leading, spacing: 4) {
                    Label("m1ddc belum terpasang", systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                    Text("brew install m1ddc")
                        .font(.caption.monospaced())
                        .textSelection(.enabled)
                }
            } else if store.monitors.isEmpty && store.disconnected.isEmpty {
                Text(store.loading ? "Membaca monitor…" : "Tidak ada monitor DDC")
                    .foregroundStyle(.secondary)
            }

            ForEach($store.monitors) { $monitor in
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(monitor.name).font(.subheadline.weight(.medium))
                        Spacer()
                        Text("\(Int(monitor.brightness.rounded()))%")
                            .font(.subheadline.monospacedDigit())
                            .foregroundStyle(.secondary)
                        if DisplayPower.isAvailable && monitor.displayID != nil {
                            Button { store.disconnect(monitor) } label: {
                                Image(systemName: "power")
                            }
                            .buttonStyle(.borderless)
                            .disabled(!store.canDisconnect)
                            .help("Matikan monitor (putuskan)")
                        }
                    }
                    Slider(value: $monitor.brightness, in: 0...100, step: 1) { editing in
                        if !editing { store.applyBrightness(monitor) }
                    }
                }
            }

            ForEach(store.disconnected) { display in
                HStack {
                    Text(display.name).font(.subheadline.weight(.medium))
                    Spacer()
                    Button("Nyalakan") { store.reconnect(display) }
                        .buttonStyle(.borderless)
                        .help("Nyalakan monitor (sambungkan kembali)")
                }
                .foregroundStyle(.secondary)
                .opacity(0.6)
            }

            Divider()

            if NightShift.isAvailable {
                Toggle(isOn: Binding(get: { store.nightShiftOn }, set: { store.setNightShift($0) })) {
                    Label("Night Shift", systemImage: "moon.fill")
                }
                .toggleStyle(.switch)

                HStack {
                    Image(systemName: "sun.min").foregroundStyle(.secondary)
                    Slider(value: $store.nightShiftStrength, in: 0...1) { editing in
                        if !editing { store.applyNightShiftStrength() }
                    }
                    .disabled(!store.nightShiftOn)
                    Image(systemName: "flame").foregroundStyle(.orange)
                }
            }

            Divider()

            Toggle("Jalankan saat login", isOn: Binding(
                get: { launchAtLogin },
                set: { on in
                    _ = try? (on ? SMAppService.mainApp.register() : SMAppService.mainApp.unregister())
                    launchAtLogin = SMAppService.mainApp.status == .enabled
                }
            ))
            .toggleStyle(.switch)
            .controlSize(.small)

            HStack {
                Button("Muat ulang") { store.refresh() }
                Spacer()
                Button("Keluar") { NSApp.terminate(nil) }
            }
            .buttonStyle(.borderless)
        }
        .padding(16)
        .frame(width: 300)
        .onAppear { store.refresh() }
    }
}

@main
struct MonitorBarApp: App {
    @StateObject private var store = Store()

    var body: some Scene {
        MenuBarExtra("Monitor", systemImage: "circle.lefthalf.filled") {
            ContentView(store: store)
        }
        .menuBarExtraStyle(.window)
    }
}
