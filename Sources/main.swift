import AppKit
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

// MARK: - State

struct Monitor: Identifiable {
    let id: Int
    let name: String
    var brightness: Double
}

@MainActor
final class Store: ObservableObject {
    @Published var monitors: [Monitor] = []
    @Published var nightShiftOn = false
    @Published var nightShiftStrength: Double = 1
    @Published var loading = false

    private let queue = DispatchQueue(label: "monitor-bar.ddc")

    func refresh() {
        loading = true
        nightShiftOn = NightShift.isEnabled()
        nightShiftStrength = Double(NightShift.strength())
        queue.async {
            let found = Self.listMonitors()
            DispatchQueue.main.async {
                self.monitors = found
                self.loading = false
            }
        }
    }

    // Parses lines like "[1] Mi Monitor (UUID)".
    nonisolated private static func listMonitors() -> [Monitor] {
        runM1ddc(["display", "list"]).split(separator: "\n").compactMap { line in
            guard line.hasPrefix("["),
                  let close = line.firstIndex(of: "]"),
                  let id = Int(line[line.index(after: line.startIndex)..<close])
            else { return nil }
            var name = line[line.index(after: close)...].trimmingCharacters(in: .whitespaces)
            if let paren = name.lastIndex(of: "(") {
                name = String(name[..<paren]).trimmingCharacters(in: .whitespaces)
            }
            let value = Double(runM1ddc(["display", "\(id)", "get", "luminance"])) ?? 50
            return Monitor(id: id, name: name, brightness: value)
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

    func applyPreset(brightness: Double, nightShift: Bool) {
        for index in monitors.indices {
            monitors[index].brightness = brightness
            applyBrightness(monitors[index])
        }
        if nightShift { nightShiftStrength = 1 }
        setNightShift(nightShift)
    }
}

// MARK: - UI

struct ContentView: View {
    @ObservedObject var store: Store

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                Button { store.applyPreset(brightness: 5, nightShift: true) } label: {
                    Label("Mode Tidur", systemImage: "moon.zzz.fill").frame(maxWidth: .infinity)
                }
                Button { store.applyPreset(brightness: 30, nightShift: false) } label: {
                    Label("Normal", systemImage: "sun.max.fill").frame(maxWidth: .infinity)
                }
            }
            .controlSize(.large)

            Divider()

            if store.monitors.isEmpty {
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
                    }
                    Slider(value: $monitor.brightness, in: 0...100, step: 1) { editing in
                        if !editing { store.applyBrightness(monitor) }
                    }
                }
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
        MenuBarExtra("Monitor", systemImage: "sun.max") {
            ContentView(store: store)
        }
        .menuBarExtraStyle(.window)
    }
}
