import Foundation
import Network
import AppKit

@MainActor
final class PrinterController: NSObject, ObservableObject {
    @Published private(set) var isRunning = false
    @Published private(set) var statusText = L10n.string("Stopped")
    @Published private(set) var ippURL: String?
    @Published private(set) var logs: [String] = []
    @Published var printerName: String
    @Published var printerNote: String

    let printerUUID: UUID
    private let userDefaultsKey: String
    private let noteUserDefaultsKey: String

    var logText: String { logs.joined(separator: "\n") }

    private var server: IPPServer?
    private var services: [NetService] = []

    init(printerName: String, userDefaultsKey: String, printerUUID: UUID = UUID()) {
        self.userDefaultsKey = userDefaultsKey
        self.noteUserDefaultsKey = "\(userDefaultsKey).note"
        self.printerName = UserDefaults.standard.string(forKey: userDefaultsKey) ?? printerName
        self.printerNote = UserDefaults.standard.string(forKey: "\(userDefaultsKey).note") ?? "Test-only virtual printer"
        self.printerUUID = printerUUID
        super.init()
    }

    func applyPrinterName() {
        let trimmed = printerName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            printerName = UserDefaults.standard.string(forKey: userDefaultsKey) ?? L10n.string("Unnamed Printer")
            return
        }

        printerName = trimmed
        UserDefaults.standard.set(trimmed, forKey: userDefaultsKey)

        guard isRunning else {
            appendLog(L10n.format("Printer name changed to %@", trimmed))
            return
        }

        appendLog(L10n.format("Printer name changed to %@. Republishing…", trimmed))
        stop()
        start()
    }


    func applyPrinterNote() {
        let trimmed = printerNote.trimmingCharacters(in: .whitespacesAndNewlines)
        printerNote = trimmed
        UserDefaults.standard.set(trimmed, forKey: noteUserDefaultsKey)

        guard isRunning else {
            appendLog(L10n.format("Printer description changed to %@", trimmed.isEmpty ? L10n.string("Empty") : trimmed))
            return
        }

        appendLog(L10n.format("Printer description changed to %@. Republishing…", trimmed.isEmpty ? L10n.string("Empty") : trimmed))
        stop()
        start()
    }

    func start() {
        guard !isRunning, server == nil else { return }
        statusText = L10n.string("Starting…")
        appendLog(L10n.string("Starting server"))

        let server = IPPServer(printerName: printerName)
        server.onLog = { [weak self] message in
            Task { @MainActor in self?.appendLog(message) }
        }
        server.onReady = { [weak self] port in
            Task { @MainActor in self?.publishBonjour(port: port) }
        }
        server.onFailure = { [weak self] error in
            Task { @MainActor in
                guard let self else { return }
                self.statusText = L10n.string("Error")
                self.isRunning = false
                self.appendLog(L10n.format("Error: %@", error.localizedDescription))
                self.cleanupServer()
            }
        }

        self.server = server
        server.start()
    }

    func stop() {
        guard isRunning || server != nil || !services.isEmpty else { return }
        services.forEach { $0.stop() }
        services.removeAll()
        cleanupServer()
        isRunning = false
        statusText = L10n.string("Stopped")
        ippURL = nil
        appendLog(L10n.string("Stopped"))
    }

    func copyLogsToClipboard() {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(logText, forType: .string)
        appendLog(L10n.string("Copied log to clipboard"))
    }

    func clearLogs() {
        logs.removeAll()
    }

    private func cleanupServer() {
        server?.stop()
        server = nil
    }

    private func publishBonjour(port: UInt16) {
        let host = Host.current().localizedName ?? "Mac"
        ippURL = "ipp://\(host).local:\(port)/ipp/print"

        let txt: [String: Data] = [
            "txtvers": data("1"),
            "qtotal": data("1"),
            "rp": data("ipp/print"),
            "ty": data(printerName),
            "product": data("(\(printerName))"),
            "note": data(printerNote),
            "priority": data("0"),
            "pdl": data("application/pdf,image/urf,image/jpeg,image/png"),
            "URF": data("V1.4,W8,SRGB24,CP1,RS300"),
            "Color": data("F"),
            "Duplex": data("F"),
            "Scan": data("F"),
            "UUID": data(printerUUID.uuidString)
        ]

        let ipp = NetService(
            domain: "local.",
            type: "_ipp._tcp.,_universal",
            name: printerName,
            port: Int32(port)
        )
        ipp.delegate = self
        ipp.setTXTRecord(NetService.data(fromTXTRecord: txt))
        ipp.publish()

        services = [ipp]
        isRunning = true
        statusText = L10n.string("Published")
        appendLog(L10n.format("Requested Bonjour publication: _ipp._tcp + _universal subtype / port %ld", Int(port)))
    }

    private func data(_ value: String) -> Data {
        Data(value.utf8)
    }

    private func appendLog(_ message: String) {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss"
        logs.append("[\(formatter.string(from: Date()))] \(message)")
        if logs.count > 300 { logs.removeFirst(logs.count - 300) }
    }
}

extension PrinterController: NetServiceDelegate {
    nonisolated func netServiceDidPublish(_ sender: NetService) {
        Task { @MainActor in
            appendLog(L10n.format("Published: %@.%@", sender.name, sender.type))
        }
    }

    nonisolated func netService(_ sender: NetService, didNotPublish errorDict: [String: NSNumber]) {
        Task { @MainActor in
            statusText = L10n.string("Publication Error")
            isRunning = false
            appendLog(L10n.format("Bonjour publication failed: %@", String(describing: errorDict)))
            services.forEach { $0.stop() }
            services.removeAll()
            cleanupServer()
        }
    }
}
