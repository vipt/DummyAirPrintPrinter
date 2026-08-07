import Foundation
import Network

final class IPPServer: @unchecked Sendable {
    var onReady: ((UInt16) -> Void)?
    var onFailure: ((Error) -> Void)?
    var onLog: ((String) -> Void)?

    private let printerName: String
    private let queue = DispatchQueue(label: "DummyAirPrintPrinter.IPPServer")
    private var listener: NWListener?
    private let lock = NSLock()
    private var connections: [NWConnection] = []

    init(printerName: String) {
        self.printerName = printerName
    }

    func start() {
        do {
            let parameters = NWParameters.tcp
            parameters.allowLocalEndpointReuse = true
            let listener = try NWListener(using: parameters, on: .any)
            self.listener = listener

            listener.stateUpdateHandler = { [weak self] state in
                guard let self else { return }
                switch state {
                case .ready:
                    if let port = listener.port?.rawValue {
                        self.onLog?(L10n.format("HTTP/IPP listener started: port %ld", Int(port)))
                        self.onReady?(port)
                    }
                case .failed(let error):
                    self.onFailure?(error)
                    self.stop()
                default:
                    break
                }
            }

            listener.newConnectionHandler = { [weak self] connection in
                self?.accept(connection)
            }
            listener.start(queue: queue)
        } catch {
            onFailure?(error)
        }
    }

    func stop() {
        listener?.cancel()
        listener = nil
        lock.lock()
        let active = connections
        connections.removeAll()
        lock.unlock()
        active.forEach { $0.cancel() }
    }

    private func accept(_ connection: NWConnection) {
        onLog?(L10n.format("Accepted TCP connection: %@", String(describing: connection.endpoint)))
        lock.lock()
        connections.append(connection)
        lock.unlock()

        var didStartReceiving = false
        connection.stateUpdateHandler = { [weak self, weak connection] state in
            guard let self, let connection else { return }

            switch state {
            case .setup:
                self.onLog?(L10n.string("Connection state: setup"))
            case .preparing:
                self.onLog?(L10n.string("Connection state: preparing"))
            case .ready:
                self.onLog?(L10n.string("Connection state: ready"))
                guard !didStartReceiving else { return }
                didStartReceiving = true
                self.receiveRequest(
                    on: connection,
                    buffer: Data(),
                    sentContinue: false,
                    didLogHead: false
                )
            case .waiting(let error):
                self.onLog?(L10n.format("Connection waiting: %@", error.localizedDescription))
            case .failed(let error):
                self.onLog?(L10n.format("Connection error: %@", error.localizedDescription))
                self.remove(connection)
            case .cancelled:
                self.onLog?(L10n.string("Connection closed"))
                self.remove(connection)
            @unknown default:
                self.onLog?(L10n.string("Connection state: unknown"))
            }
        }
        connection.start(queue: queue)
    }

    private func receiveRequest(
        on connection: NWConnection,
        buffer: Data,
        sentContinue: Bool,
        didLogHead: Bool
    ) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 1_048_576) { [weak self] data, _, isComplete, error in
            guard let self else { return }

            var combined = buffer
            if let data, !data.isEmpty {
                combined.append(data)
            }

            var loggedHead = didLogHead
            if !loggedHead, let head = HTTPRequest.parseHead(combined) {
                loggedHead = true
                self.onLog?(L10n.format("HTTP request: %@ %@, Content-Length=%@, Transfer-Encoding=%@, Expect=%@", head.method, head.path, head.contentLength.map(String.init) ?? L10n.string("none"), head.headers["transfer-encoding"] ?? L10n.string("none"), head.headers["expect"] ?? L10n.string("none")))
            }

            // Some clients close immediately after sending bytes. Process any
            // complete request before treating the terminal receive error as fatal.
            if let request = HTTPRequest.parse(combined) {
                self.handle(request, on: connection)
                return
            }

            if let error {
                self.onLog?(L10n.format("Receive error: %@", error.localizedDescription))
                connection.cancel()
                return
            }

            // AirPrint clients commonly send `Expect: 100-continue` and wait for
            // the interim response before transmitting the IPP request body.
            if !sentContinue,
               let head = HTTPRequest.parseHead(combined),
               head.expectsContinue,
               head.needsMoreBodyData(in: combined) {
                self.onLog?(L10n.string("Received HTTP Expect: 100-continue"))
                let interim = Data("HTTP/1.1 100 Continue\r\n\r\n".utf8)
                connection.send(content: interim, completion: .contentProcessed { error in
                    if let error {
                        self.onLog?(L10n.format("100 Continue send error: %@", error.localizedDescription))
                        connection.cancel()
                    } else {
                        self.receiveRequest(
                            on: connection,
                            buffer: combined,
                            sentContinue: true,
                            didLogHead: loggedHead
                        )
                    }
                })
            } else if isComplete || combined.count > 8_388_608 {
                self.sendHTTP(status: "400 Bad Request", contentType: "text/plain", body: Data("Bad Request".utf8), on: connection)
            } else {
                self.receiveRequest(
                    on: connection,
                    buffer: combined,
                    sentContinue: sentContinue,
                    didLogHead: loggedHead
                )
            }
        }
    }

    private func handle(_ request: HTTPRequest, on connection: NWConnection) {
        guard request.path == "/ipp/print" else {
            sendHTTP(status: "404 Not Found", contentType: "text/plain", body: Data("Not Found".utf8), on: connection)
            return
        }

        guard request.method == "POST" else {
            sendHTTP(status: "200 OK", contentType: "text/plain", body: Data("Dummy AirPrint Printer".utf8), on: connection)
            return
        }

        guard let ippRequest = IPPRequest(data: request.body) else {
            sendHTTP(status: "400 Bad Request", contentType: "text/plain", body: Data("Invalid IPP".utf8), on: connection)
            return
        }

        let op = String(format: "0x%04X", ippRequest.operationID)
        onLog?(L10n.format("IPP request %@, request-id=%u, %ld bytes", op, ippRequest.requestID, request.body.count))

        let response: Data
        switch ippRequest.operationID {
        case 0x000B: // Get-Printer-Attributes
            let advertisedHost = request.headers["host"] ?? "localhost"
            response = IPPResponse.printerAttributes(
                requestID: ippRequest.requestID,
                printerName: printerName,
                advertisedHost: advertisedHost
            )
        case 0x0002, 0x0004: // Print-Job / Validate-Job
            response = IPPResponse.acceptedJob(requestID: ippRequest.requestID)
            onLog?(L10n.string("Discarded print job"))
        default:
            response = IPPResponse.unsupportedOperation(requestID: ippRequest.requestID)
        }

        sendHTTP(status: "200 OK", contentType: "application/ipp", body: response, on: connection)
    }

    private func sendHTTP(status: String, contentType: String, body: Data, on connection: NWConnection) {
        let header = "HTTP/1.1 \(status)\r\nContent-Type: \(contentType)\r\nContent-Length: \(body.count)\r\nConnection: close\r\n\r\n"
        var response = Data(header.utf8)
        response.append(body)
        connection.send(content: response, completion: .contentProcessed { _ in
            connection.cancel()
        })
    }

    private func remove(_ connection: NWConnection) {
        lock.lock()
        connections.removeAll { $0 === connection }
        lock.unlock()
    }
}

private struct HTTPRequest {
    struct Head {
        let method: String
        let path: String
        let headers: [String: String]
        let bodyStart: Int
        let contentLength: Int?

        var isChunked: Bool {
            headers["transfer-encoding"]?.lowercased().contains("chunked") == true
        }

        func needsMoreBodyData(in data: Data) -> Bool {
            if isChunked {
                return HTTPRequest.decodeChunkedBody(data.subdata(in: bodyStart..<data.count)) == nil
            }
            guard let contentLength else { return true }
            return data.count < bodyStart + contentLength
        }

        var expectsContinue: Bool {
            headers["expect"]?.lowercased().contains("100-continue") == true
        }
    }

    let method: String
    let path: String
    let headers: [String: String]
    let body: Data

    static func parseHead(_ data: Data) -> Head? {
        let delimiter = Data("\r\n\r\n".utf8)
        guard let range = data.range(of: delimiter) else { return nil }
        let headerData = data[..<range.lowerBound]
        guard let headerText = String(data: headerData, encoding: .utf8) else { return nil }
        let lines = headerText.components(separatedBy: "\r\n")
        guard let first = lines.first else { return nil }
        let parts = first.split(separator: " ")
        guard parts.count >= 2 else { return nil }

        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            guard let colon = line.firstIndex(of: ":") else { continue }
            let key = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
            let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            headers[key] = value
        }

        return Head(
            method: String(parts[0]),
            path: String(parts[1]),
            headers: headers,
            bodyStart: range.upperBound,
            contentLength: headers["content-length"].flatMap(Int.init)
        )
    }

    static func parse(_ data: Data) -> HTTPRequest? {
        guard let head = parseHead(data) else { return nil }

        let body: Data
        if head.isChunked {
            guard let decoded = decodeChunkedBody(data.subdata(in: head.bodyStart..<data.count)) else { return nil }
            body = decoded
        } else if let contentLength = head.contentLength {
            guard data.count >= head.bodyStart + contentLength else { return nil }
            body = data.subdata(in: head.bodyStart..<(head.bodyStart + contentLength))
        } else {
            // A POST without Content-Length may still arrive in a single TCP read.
            // IPP always starts with an 8-byte header, so wait until at least that
            // much body data is present instead of treating the body as empty.
            guard data.count >= head.bodyStart + 8 else { return nil }
            body = data.subdata(in: head.bodyStart..<data.count)
        }

        return HTTPRequest(method: head.method, path: head.path, headers: head.headers, body: body)
    }

    static func decodeChunkedBody(_ data: Data) -> Data? {
        var cursor = data.startIndex
        var decoded = Data()
        let crlf = Data("\r\n".utf8)

        while true {
            guard let lineRange = data.range(of: crlf, options: [], in: cursor..<data.endIndex) else { return nil }
            guard let line = String(data: data[cursor..<lineRange.lowerBound], encoding: .ascii) else { return nil }
            let sizeText = line.split(separator: ";", maxSplits: 1).first.map(String.init) ?? line
            guard let size = Int(sizeText.trimmingCharacters(in: .whitespacesAndNewlines), radix: 16) else { return nil }
            cursor = lineRange.upperBound

            if size == 0 {
                // Accept either the final CRLF immediately or optional trailers.
                if data.count >= cursor + 2 { return decoded }
                return nil
            }

            guard data.count >= cursor + size + 2 else { return nil }
            decoded.append(data[cursor..<(cursor + size)])
            cursor += size
            guard data[cursor] == 13, data[cursor + 1] == 10 else { return nil }
            cursor += 2
        }
    }
}

private struct IPPRequest {
    let operationID: UInt16
    let requestID: UInt32

    init?(data: Data) {
        guard data.count >= 8 else { return nil }
        operationID = data.readUInt16BE(at: 2)
        requestID = data.readUInt32BE(at: 4)
    }
}

private enum IPPResponse {
    static func printerAttributes(
        requestID: UInt32,
        printerName: String,
        advertisedHost: String
    ) -> Data {
        var b = Builder(status: 0x0000, requestID: requestID)
        b.beginGroup(0x01) // operation-attributes-tag
        b.attribute(tag: 0x47, name: "attributes-charset", value: "utf-8")
        b.attribute(tag: 0x48, name: "attributes-natural-language", value: "en")

        b.beginGroup(0x04) // printer-attributes-tag
        b.attribute(tag: 0x45, name: "printer-uri-supported", value: "ipp://\(advertisedHost)/ipp/print")
        b.attribute(tag: 0x44, name: "uri-authentication-supported", value: "none")
        b.attribute(tag: 0x44, name: "uri-security-supported", value: "none")
        b.attribute(tag: 0x42, name: "printer-name", value: printerName)
        b.attribute(tag: 0x41, name: "printer-info", value: printerName)
        b.attribute(tag: 0x41, name: "printer-location", value: "Test Mac")
        b.attribute(tag: 0x47, name: "charset-configured", value: "utf-8")
        b.attribute(tag: 0x47, name: "charset-supported", value: "utf-8")
        b.attribute(tag: 0x48, name: "natural-language-configured", value: "en")
        b.attribute(tag: 0x48, name: "generated-natural-language-supported", value: "en")
        b.attribute(tag: 0x41, name: "printer-make-and-model", value: "Dummy AirPrint Printer 1.0")
        b.integer(tag: 0x23, name: "printer-state", value: 3)
        b.attribute(tag: 0x44, name: "printer-state-reasons", value: "none")
        b.boolean(name: "printer-is-accepting-jobs", value: true)
        b.integer(tag: 0x21, name: "queued-job-count", value: 0)
        b.integer(tag: 0x21, name: "printer-up-time", value: 1)
        b.boolean(name: "multiple-document-jobs-supported", value: false)
        b.attribute(tag: 0x44, name: "ipp-versions-supported", values: ["1.1", "2.0"])
        b.integer(tag: 0x23, name: "operations-supported", values: [0x0002, 0x0004, 0x000B])
        b.attribute(tag: 0x49, name: "document-format-supported", values: ["application/pdf", "image/urf", "image/jpeg", "image/png"])
        b.attribute(tag: 0x49, name: "document-format-default", value: "application/pdf")
        b.attribute(tag: 0x44, name: "print-color-mode-supported", value: "monochrome")
        b.attribute(tag: 0x44, name: "print-color-mode-default", value: "monochrome")
        b.attribute(tag: 0x44, name: "sides-supported", value: "one-sided")
        b.attribute(tag: 0x44, name: "sides-default", value: "one-sided")
        b.attribute(tag: 0x44, name: "media-supported", values: ["iso_a4_210x297mm", "na_letter_8.5x11in"])
        b.attribute(tag: 0x44, name: "media-default", value: "iso_a4_210x297mm")
        b.attribute(tag: 0x44, name: "urf-supported", values: ["V1.4", "W8", "SRGB24", "CP1", "RS300"])
        b.boolean(name: "color-supported", value: false)
        return b.finish()
    }

    static func acceptedJob(requestID: UInt32) -> Data {
        var b = Builder(status: 0x0000, requestID: requestID)
        b.beginGroup(0x01)
        b.attribute(tag: 0x47, name: "attributes-charset", value: "utf-8")
        b.attribute(tag: 0x48, name: "attributes-natural-language", value: "en")
        b.beginGroup(0x02)
        b.integer(tag: 0x21, name: "job-id", value: 1)
        b.attribute(tag: 0x45, name: "job-uri", value: "ipp://localhost/ipp/print/1")
        b.integer(tag: 0x23, name: "job-state", value: 9) // completed
        return b.finish()
    }

    static func unsupportedOperation(requestID: UInt32) -> Data {
        var b = Builder(status: 0x0501, requestID: requestID)
        b.beginGroup(0x01)
        b.attribute(tag: 0x47, name: "attributes-charset", value: "utf-8")
        b.attribute(tag: 0x48, name: "attributes-natural-language", value: "en")
        return b.finish()
    }

    private struct Builder {
        var data = Data()

        init(status: UInt16, requestID: UInt32) {
            data.append(contentsOf: [0x02, 0x00]) // IPP/2.0
            data.appendUInt16BE(status)
            data.appendUInt32BE(requestID)
        }

        mutating func beginGroup(_ tag: UInt8) { data.append(tag) }

        mutating func attribute(tag: UInt8, name: String, value: String) {
            attribute(tag: tag, name: name, values: [value])
        }

        mutating func attribute(tag: UInt8, name: String, values: [String]) {
            for (index, value) in values.enumerated() {
                data.append(tag)
                data.appendString(index == 0 ? name : "")
                data.appendString(value)
            }
        }

        mutating func integer(tag: UInt8, name: String, value: Int32) {
            integer(tag: tag, name: name, values: [value])
        }

        mutating func integer(tag: UInt8, name: String, values: [Int32]) {
            for (index, value) in values.enumerated() {
                data.append(tag)
                data.appendString(index == 0 ? name : "")
                data.appendUInt16BE(4)
                data.appendUInt32BE(UInt32(bitPattern: value))
            }
        }

        mutating func boolean(name: String, value: Bool) {
            data.append(0x22)
            data.appendString(name)
            data.appendUInt16BE(1)
            data.append(value ? 1 : 0)
        }

        mutating func finish() -> Data {
            data.append(0x03) // end-of-attributes-tag
            return data
        }
    }
}

private extension Data {
    func readUInt16BE(at offset: Int) -> UInt16 {
        (UInt16(self[offset]) << 8) | UInt16(self[offset + 1])
    }

    func readUInt32BE(at offset: Int) -> UInt32 {
        (UInt32(self[offset]) << 24) |
        (UInt32(self[offset + 1]) << 16) |
        (UInt32(self[offset + 2]) << 8) |
        UInt32(self[offset + 3])
    }

    mutating func appendUInt16BE(_ value: UInt16) {
        append(UInt8((value >> 8) & 0xff))
        append(UInt8(value & 0xff))
    }

    mutating func appendUInt32BE(_ value: UInt32) {
        append(UInt8((value >> 24) & 0xff))
        append(UInt8((value >> 16) & 0xff))
        append(UInt8((value >> 8) & 0xff))
        append(UInt8(value & 0xff))
    }

    mutating func appendString(_ value: String) {
        let bytes = Data(value.utf8)
        appendUInt16BE(UInt16(clamping: bytes.count))
        append(bytes.prefix(Int(UInt16.max)))
    }
}
