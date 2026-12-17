import AppKit
import ApplicationServices
import SwiftUI
import ServiceManagement
import UniformTypeIdentifiers

struct GestureBinding: Codable, Identifiable {
    var trigger: String
    var tapPassthrough: Bool
    var clickAction: String? = nil
    var left: String? = nil
    var right: String? = nil
    var up: String? = nil
    var down: String? = nil
    var ring: ActionRing? = nil
    var id: String { trigger }
}
struct GestureConfiguration: Codable {
    var schema: Int = 1
    var enabled = false
    var distance: Double = 360
    var dominance: Double = 1.25
    var bindings: [GestureBinding] = [
        .init(trigger: "Mouse4", tapPassthrough: true, left: "CMD+[", right: "CMD+]"),
        .init(trigger: "Mouse5", tapPassthrough: true, left: "CTRL+LEFT", right: "CTRL+RIGHT", up: "CTRL+UP", down: "CTRL+DOWN")
    ]
    static func encode(_ config: Self) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(config)
    }
    static func decode(_ data: Data) throws -> Self {
        guard data.count <= 65_536 else { throw ConfigurationError.message("Configuration exceeds 64 KiB.") }
        let bom: [UInt8] = [0xef, 0xbb, 0xbf]
        let json = data.starts(with: bom) ? Data(data.dropFirst(bom.count)) : data
        return try JSONDecoder().decode(Self.self, from: json)
    }
}
enum ConfigurationError: LocalizedError {
    case message(String)
    var errorDescription: String? { if case .message(let text) = self { return text }; return nil }
}

// Settings and the event tap are confined to the main run loop.
final class AppModel: ObservableObject {
    @Published var draft = GestureConfiguration()
    @Published var status = "Gestures are disabled. Configure them, then enable explicitly."
    @Published var running = false
    @Published var loginStatus = SMAppService.mainApp.status
    @Published var lastAction = ""
    @Published var resumeAtLaunch = UserDefaults.standard.bool(forKey: "resumeAtLaunch") {
        didSet { UserDefaults.standard.set(resumeAtLaunch, forKey: "resumeAtLaunch") }
    }
    let directory: URL
    let file: URL
    var engine: OpaquePointer
    var input: InputMonitor!
    var onRunningChanged: (() -> Void)?
    private var originalData: Data?
    private(set) var active = GestureConfiguration()
    private var hasAppliedConfiguration = false

    init() {
        directory = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("GestureLite", isDirectory: true)
        file = directory.appendingPathComponent("config.json")
        engine = gl_new()!
        input = InputMonitor(model: self)
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            if FileManager.default.fileExists(atPath: file.path) {
                let data = try Data(contentsOf: file)
                originalData = data
                let loaded = try GestureConfiguration.decode(data)
                guard loaded.bindings.allSatisfy({ ($0.ring?.slots.count ?? 8) == 8 }) else { throw ConfigurationError.message("Each ring needs eight slots.") }
                draft = loaded
            } else {
                let data = try GestureConfiguration.encode(draft)
                try data.write(to: file, options: .atomic)
                originalData = data
            }
            // Never activate global input hooks just by launching or reading JSON.
            var safe = draft
            safe.enabled = false
            try Self.configure(safe, on: engine)
            active = safe
            draft.enabled = false
            hasAppliedConfiguration = true
        } catch {
            draft = GestureConfiguration()
            status = "Configuration was not loaded: \(error.localizedDescription). Original file preserved."
        }
    }
    deinit { input.stop(); gl_free(engine) }

    static func configure(_ config: GestureConfiguration, on handle: OpaquePointer) throws {
        let data = try GestureConfiguration.encode(config)
        guard data.count <= 65536 else { throw ConfigurationError.message("Settings exceed 64 KiB.") }
        guard let json = String(data: data, encoding: .utf8) else { throw ConfigurationError.message("Invalid UTF-8") }
        let ok = json.withCString { gl_configure(handle, $0) }
        if ok == 0 {
            let reason = gl_error(handle).map { String(cString: $0) } ?? "Invalid configuration"
            throw ConfigurationError.message(reason)
        }
    }
    static func validatedBackup(_ data: Data) throws -> GestureConfiguration {
        var config = try GestureConfiguration.decode(data)
        config.enabled = false
        let temporary = gl_new()!
        defer { gl_free(temporary) }
        try configure(config, on: temporary)
        return config
    }
    func revertEdits() {
        guard hasAppliedConfiguration else { return }
        draft = active
        status = "Reverted to the last applied settings."
    }
    func exportSettings() {
        guard hasAppliedConfiguration else {
            status = "Apply a valid configuration before exporting."
            return
        }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = "GestureLite-backup.json"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        guard url.resolvingSymlinksInPath().standardizedFileURL != file.resolvingSymlinksInPath().standardizedFileURL else {
            status = "Choose a backup destination other than the live configuration."
            return
        }
        do {
            var backup = active
            backup.enabled = false
            try GestureConfiguration.encode(backup).write(to: url, options: .atomic)
            status = "Exported the last applied settings."
        } catch { status = "Export failed: \(error.localizedDescription)" }
    }
    func restoreSettings() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            var restored = try Self.validatedBackup(Data(contentsOf: url))
            restored.enabled = running
            draft = restored
            status = "Backup loaded for review. Choose Save and Apply to use it."
        } catch { status = "Restore failed: \(error.localizedDescription)" }
    }
    func refreshLoginStatus() { loginStatus = SMAppService.mainApp.status }
    func changeLoginItem() {
        let service = SMAppService.mainApp
        defer { refreshLoginStatus() }
        do {
            if service.status == .enabled || service.status == .requiresApproval {
                try service.unregister()
                status = "Launch at login disabled."
            } else {
                try service.register()
                status = service.status == .requiresApproval
                    ? "Approve GestureLite in System Settings → General → Login Items."
                    : "GestureLite is registered to open at login."
            }
        } catch { status = "Could not change launch at login: \(error.localizedDescription)" }
    }
    func save() {
        do {
            // Validate against a disposable engine first, leaving live holds untouched.
            let temporary = gl_new()!
            defer { gl_free(temporary) }
            var candidate = draft
            candidate.enabled = running
            try Self.configure(candidate, on: temporary)
            let current = try Data(contentsOf: file)
            guard current == originalData else {
                throw ConfigurationError.message("config.json changed outside Settings. Reopen the app before saving; external changes were preserved.")
            }
            let data = try GestureConfiguration.encode(candidate)
            let backup = directory.appendingPathComponent("config.backup-\(UUID().uuidString).json")
            try current.write(to: backup, options: .withoutOverwriting)
            try data.write(to: file, options: .atomic)
            originalData = data
            input.cancelRing()
            try Self.configure(candidate, on: engine)
            active = candidate
            draft = candidate
            hasAppliedConfiguration = true
            status = "Saved. Click actions run on release; gestures still run once per press."
        } catch { status = "Not saved: \(error.localizedDescription)" }
    }
    func resumeIfRequested() {
        if resumeAtLaunch && UserDefaults.standard.bool(forKey: "lastRequestedEnabled") {
            setEnabled(true, remember: false)
        }
    }
    func setEnabled(_ enabled: Bool, remember: Bool = true) {
        lastAction = ""
        input.cancelRing()
        if !enabled {
            if remember { UserDefaults.standard.set(false, forKey: "lastRequestedEnabled") }
            gl_disable(engine)
            running = false
            draft.enabled = false
            active.enabled = false
            status = "Gestures disabled. Pending holds were cancelled."
            onRunningChanged?()
            return
        }
        guard hasAppliedConfiguration else {
            status = "Restore or save a valid configuration before enabling gestures."
            return
        }
        do {
            // Enabling uses the saved/applied mappings, not an unvalidated editor draft.
            var config = active
            config.enabled = true
            try input.start()
            try Self.configure(config, on: engine)
            running = true
            draft.enabled = true
            active = config
            if remember { UserDefaults.standard.set(true, forKey: "lastRequestedEnabled") }
            status = "Gestures enabled. Release all trigger buttons before starting a gesture."
        } catch {
            input.stop()
            gl_disable(engine)
            running = false
            draft.enabled = false
            status = error.localizedDescription
        }
        onRunningChanged?()
    }
    func inputFailed(_ reason: String) {
        input.cancelRing()
        gl_disable(engine)
        running = false
        draft.enabled = false
        active.enabled = false
        status = "Gestures stopped: \(reason). Release trigger buttons, then enable again."
        onRunningChanged?()
    }
    func requestPermissions() {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
        _ = CGRequestListenEventAccess()
        _ = CGRequestPostEventAccess()
        status = "Review macOS Privacy & Security permissions for GestureLite, then return and enable gestures."
    }
    func openConfiguration() { NSWorkspace.shared.open(file) }
    func logFailure(_ text: String) {
        // Only operational failures; no key streams, pointer history or telemetry.
        let line = "\(ISO8601DateFormatter().string(from: Date())) \(text)\n"
        let log = directory.appendingPathComponent("gesturelite.log")
        if let size = try? log.resourceValues(forKeys: [.fileSizeKey]).fileSize, size > 262_144 {
            try? FileManager.default.removeItem(at: log.appendingPathExtension("previous"))
            try? FileManager.default.moveItem(at: log, to: log.appendingPathExtension("previous"))
        }
        if !FileManager.default.fileExists(atPath: log.path) { FileManager.default.createFile(atPath: log.path, contents: nil) }
        if let handle = try? FileHandle(forWritingTo: log) {
            defer { try? handle.close() }
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: Data(line.utf8))
        }
    }
}
