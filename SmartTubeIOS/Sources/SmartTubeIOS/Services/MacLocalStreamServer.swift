#if os(macOS)
import Foundation
import Network
import os

private let streamServerLog = Logger(subsystem: "com.void.smarttube.app", category: "MacLocalStreamServer")

// MARK: - MacLocalStreamServer

/// Lightweight loopback (`127.0.0.1`) HTTP/1.1 byte-range media proxy for `MacGooglePlayerViewModel`.
///
/// Why this exists:
/// 1. **Instant Direct Streaming (~300ms time-to-first-frame):** YouTube CDN URLs (`c=ANDROID`,
///    `c=ANDROID_VR`, `c=WEB`) require the exact client `User-Agent` header + `alr=yes`. Direct
///    `<video src="https://...googlevideo.com/...">` inside `WKWebView` sends Safari's UA and can
///    hit HTTP 403 or slow probes. Proxying over `127.0.0.1` attaches the exact `User-Agent`,
///    forwards `Range: bytes=...` (`206 Partial Content`) for instant timeline scrubbing, and
///    streams bytes directly to `<video>` with zero buffering delay.
/// 2. **Zero-Latency Offline Playback:** Streams downloaded `.mp4` files from `DownloadStore`
///    with full `206 Partial Content` byte-range support and zero sandbox file-origin restrictions.
final class MacLocalStreamServer: @unchecked Sendable {
    static let shared = MacLocalStreamServer()

    enum StreamEntry: Sendable {
        case localFile(URL)
        case remote(url: URL, userAgent: String, mimeType: String)
    }

    private let lock = NSLock()
    private var entries: [String: StreamEntry] = [:]
    private var entryOrder: [String] = []
    private var listener: NWListener?
    private var boundPort: UInt16 = 0
    private let listenerQueue = DispatchQueue(label: "com.void.smarttube.localstream.listener", qos: .userInteractive)
    private static let upstreamSession: URLSession = {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 20
        cfg.timeoutIntervalForResource = 3600
        cfg.httpMaximumConnectionsPerHost = 8
        cfg.waitsForConnectivity = false
        return URLSession(configuration: cfg)
    }()

    private init() {
        startIfNeeded()
    }

    // MARK: - Registration

    func registerLocalFile(_ fileURL: URL) -> URL? {
        guard ensureRunningPort() > 0 else { return nil }
        let token = UUID().uuidString.lowercased()
        store(token: token, entry: .localFile(fileURL))
        return URL(string: "http://127.0.0.1:\(currentPort)/stream/\(token).mp4")
    }

    func registerRemoteStream(url: URL, userAgent: String, mimeType: String = "video/mp4") -> URL? {
        guard ensureRunningPort() > 0 else { return nil }
        let token = UUID().uuidString.lowercased()
        let ext = mimeType.contains("audio") ? "m4a" : (mimeType.contains("webm") ? "webm" : "mp4")
        store(token: token, entry: .remote(url: Self.withAlrYes(url), userAgent: userAgent, mimeType: mimeType))
        return URL(string: "http://127.0.0.1:\(currentPort)/stream/\(token).\(ext)")
    }

    private var currentPort: UInt16 {
        lock.lock()
        defer { lock.unlock() }
        return boundPort
    }

    private func store(token: String, entry: StreamEntry) {
        lock.lock()
        defer { lock.unlock() }
        entries[token] = entry
        entryOrder.append(token)
        if entryOrder.count > 80 {
            let evicted = entryOrder.removeFirst()
            entries.removeValue(forKey: evicted)
        }
    }

    private func lookup(token: String) -> StreamEntry? {
        lock.lock()
        defer { lock.unlock() }
        return entries[token]
    }

    // MARK: - Listener Lifecycle

    private func ensureRunningPort() -> UInt16 {
        let existing = currentPort
        if existing > 0 { return existing }
        startIfNeeded()
        // Wait briefly (up to 400ms) on first call for loopback port assignment
        for _ in 0..<40 {
            let p = currentPort
            if p > 0 { return p }
            Thread.sleep(forTimeInterval: 0.01)
        }
        return currentPort
    }

    private func startIfNeeded() {
        lock.lock()
        if listener != nil {
            lock.unlock()
            return
        }
        let params = NWParameters.tcp
        params.requiredLocalEndpoint = NWEndpoint.hostPort(host: .ipv4(.loopback), port: .any)
        params.allowLocalEndpointReuse = true
        guard let nwListener = try? NWListener(using: params) else {
            lock.unlock()
            return
        }
        listener = nwListener
        lock.unlock()

        nwListener.stateUpdateHandler = { [weak self] state in
            guard let self else { return }
            switch state {
            case .ready:
                if let port = nwListener.port?.rawValue {
                    self.lock.lock()
                    self.boundPort = port
                    self.lock.unlock()
                    streamServerLog.notice("MacLocalStreamServer listening on 127.0.0.1:\(port, privacy: .public)")
                }
            case .failed(let err):
                streamServerLog.error("MacLocalStreamServer failed: \(err.localizedDescription, privacy: .public)")
                self.lock.lock()
                self.listener = nil
                self.boundPort = 0
                self.lock.unlock()
            default:
                break
            }
        }

        nwListener.newConnectionHandler = { [weak self] connection in
            self?.handleConnection(connection)
        }
        nwListener.start(queue: listenerQueue)
    }

    // MARK: - HTTP Connection Handling

    private func handleConnection(_ connection: NWConnection) {
        let connQueue = DispatchQueue(label: "com.void.smarttube.localstream.conn", qos: .userInteractive)
        connection.start(queue: connQueue)
        readHTTPRequestHeader(from: connection, accumulated: Data())
    }

    private func readHTTPRequestHeader(from connection: NWConnection, accumulated: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 16_384) { [weak self] data, _, isComplete, error in
            guard let self else {
                connection.cancel()
                return
            }
            if error != nil {
                connection.cancel()
                return
            }
            var buffer = accumulated
            if let data, !data.isEmpty {
                buffer.append(data)
            }
            if let separatorRange = buffer.range(of: Data("\r\n\r\n".utf8)) {
                let headerData = buffer.subdata(in: 0..<separatorRange.lowerBound)
                let headerText = String(data: headerData, encoding: .utf8) ?? ""
                self.dispatchRequest(headerText: headerText, connection: connection)
                return
            }
            if isComplete || buffer.count > 65_536 {
                connection.cancel()
                return
            }
            self.readHTTPRequestHeader(from: connection, accumulated: buffer)
        }
    }

    private func dispatchRequest(headerText: String, connection: NWConnection) {
        let lines = headerText.components(separatedBy: "\r\n")
        guard let requestLine = lines.first else {
            connection.cancel()
            return
        }
        let parts = requestLine.split(separator: " ")
        guard parts.count >= 2 else {
            connection.cancel()
            return
        }
        let method = String(parts[0]).uppercased()
        let rawPath = String(parts[1])
        let isHead = (method == "HEAD")
        guard method == "GET" || isHead else {
            sendSimpleError(status: "405 Method Not Allowed", on: connection)
            return
        }

        var rangeHeader: String?
        for line in lines.dropFirst() {
            if line.lowercased().hasPrefix("range:") {
                rangeHeader = line.dropFirst(6).trimmingCharacters(in: .whitespaces)
                break
            }
        }

        // Extract token from /stream/<token>.mp4
        let cleanPath = rawPath.split(separator: "?").first.map(String.init) ?? rawPath
        let lastSegment = cleanPath.split(separator: "/").last.map(String.init) ?? ""
        let token = lastSegment.split(separator: ".").first.map(String.init) ?? lastSegment

        guard let entry = lookup(token: token) else {
            sendSimpleError(status: "404 Not Found", on: connection)
            return
        }

        switch entry {
        case .localFile(let fileURL):
            Task.detached(priority: .userInitiated) {
                await Self.serveLocalFile(
                    fileURL: fileURL,
                    rangeHeader: rangeHeader,
                    isHead: isHead,
                    connection: connection
                )
            }
        case .remote(let remoteURL, let userAgent, let mimeType):
            Task.detached(priority: .userInitiated) {
                await Self.serveRemoteStream(
                    url: remoteURL,
                    userAgent: userAgent,
                    fallbackMime: mimeType,
                    rangeHeader: rangeHeader,
                    isHead: isHead,
                    connection: connection
                )
            }
        }
    }

    // MARK: - Local Offline File Streaming (206 Partial Content)

    private static func serveLocalFile(
        fileURL: URL,
        rangeHeader: String?,
        isHead: Bool,
        connection: NWConnection
    ) async {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: fileURL.path),
            let totalSize = (attrs[.size] as? NSNumber)?.int64Value,
            totalSize > 0
        else {
            sendSimpleErrorStatic(status: "404 Not Found", on: connection)
            return
        }

        let (start, end, isPartial) = parseByteRange(rangeHeader, totalLength: totalSize)
        guard start <= end, end < totalSize else {
            let errHdr = "HTTP/1.1 416 Range Not Satisfiable\r\nContent-Range: bytes */\(totalSize)\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"
            _ = try? await sendData(Data(errHdr.utf8), on: connection, isComplete: true)
            connection.cancel()
            return
        }

        let contentLength = end - start + 1
        let statusLine = isPartial ? "HTTP/1.1 206 Partial Content" : "HTTP/1.1 200 OK"
        var headers = [
            statusLine,
            "Content-Type: video/mp4",
            "Accept-Ranges: bytes",
            "Content-Length: \(contentLength)",
            "Access-Control-Allow-Origin: *",
            "Cache-Control: no-store",
            "Connection: close",
        ]
        if isPartial {
            headers.append("Content-Range: bytes \(start)-\(end)/\(totalSize)")
        }
        let headerBlock = headers.joined(separator: "\r\n") + "\r\n\r\n"

        do {
            try await sendData(Data(headerBlock.utf8), on: connection, isComplete: isHead)
            if isHead {
                connection.cancel()
                return
            }
            let handle = try FileHandle(forReadingFrom: fileURL)
            defer { try? handle.close() }
            try handle.seek(toOffset: UInt64(start))

            var remaining = contentLength
            let chunkSize = 262_144
            while remaining > 0 {
                let toRead = Int(min(Int64(chunkSize), remaining))
                guard let chunk = try handle.read(upToCount: toRead), !chunk.isEmpty else { break }
                remaining -= Int64(chunk.count)
                try await sendData(chunk, on: connection, isComplete: remaining <= 0)
            }
        } catch {
            // Client closed socket (normal during video seek)
        }
        connection.cancel()
    }

    // MARK: - Remote YouTube CDN Stream Proxy (Forwards Range + Exact User-Agent)

    private static func serveRemoteStream(
        url: URL,
        userAgent: String,
        fallbackMime: String,
        rangeHeader: String?,
        isHead: Bool,
        connection: NWConnection
    ) async {
        var req = URLRequest(url: url)
        req.httpMethod = isHead ? "HEAD" : "GET"
        req.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        req.setValue("*/*", forHTTPHeaderField: "Accept")
        if let rangeHeader, !rangeHeader.isEmpty {
            req.setValue(rangeHeader, forHTTPHeaderField: "Range")
        }

        do {
            let (bytes, response) = try await upstreamSession.bytes(for: req)
            guard let http = response as? HTTPURLResponse else {
                sendSimpleErrorStatic(status: "502 Bad Gateway", on: connection)
                return
            }

            let code = http.statusCode
            let reason: String = {
                switch code {
                case 200: return "OK"
                case 206: return "Partial Content"
                case 403: return "Forbidden"
                case 404: return "Not Found"
                case 416: return "Range Not Satisfiable"
                default: return "Response"
                }
            }()

            let rawMime = http.value(forHTTPHeaderField: "Content-Type") ?? fallbackMime
            let cleanMime = rawMime.split(separator: ";").first.map(String.init) ?? fallbackMime
            var headers = [
                "HTTP/1.1 \(code) \(reason)",
                "Content-Type: \(cleanMime)",
                "Accept-Ranges: bytes",
                "Access-Control-Allow-Origin: *",
                "Cache-Control: no-store",
                "Connection: close",
            ]
            if let contentLength = http.value(forHTTPHeaderField: "Content-Length") {
                headers.append("Content-Length: \(contentLength)")
            } else if http.expectedContentLength > 0 {
                headers.append("Content-Length: \(http.expectedContentLength)")
            }
            if let contentRange = http.value(forHTTPHeaderField: "Content-Range") {
                headers.append("Content-Range: \(contentRange)")
            }
            let headerBlock = headers.joined(separator: "\r\n") + "\r\n\r\n"

            try await sendData(Data(headerBlock.utf8), on: connection, isComplete: isHead || code >= 400)
            if isHead || code >= 400 {
                connection.cancel()
                return
            }

            var chunk = Data()
            chunk.reserveCapacity(65_536)
            for try await b in bytes {
                chunk.append(b)
                if chunk.count >= 65_536 {
                    try await sendData(chunk, on: connection, isComplete: false)
                    chunk.removeAll(keepingCapacity: true)
                }
            }
            if !chunk.isEmpty {
                try await sendData(chunk, on: connection, isComplete: true)
            } else {
                try await sendData(Data(), on: connection, isComplete: true)
            }
        } catch {
            // Normal when HTML5 <video> aborts an old byte-range connection on user scrub
        }
        connection.cancel()
    }

    // MARK: - Helpers

    private static func parseByteRange(_ header: String?, totalLength: Int64) -> (Int64, Int64, Bool) {
        guard let header, header.lowercased().hasPrefix("bytes=") else {
            return (0, totalLength - 1, false)
        }
        let spec = header.dropFirst(6).split(separator: ",").first.map(String.init) ?? ""
        let parts = spec.split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 2 else {
            return (0, totalLength - 1, false)
        }
        let startStr = String(parts[0]).trimmingCharacters(in: .whitespaces)
        let endStr = String(parts[1]).trimmingCharacters(in: .whitespaces)

        if startStr.isEmpty, let suffix = Int64(endStr), suffix > 0 {
            let start = max(0, totalLength - suffix)
            return (start, totalLength - 1, true)
        }
        let start = Int64(startStr) ?? 0
        let end = endStr.isEmpty ? (totalLength - 1) : min(totalLength - 1, Int64(endStr) ?? (totalLength - 1))
        return (max(0, start), end, true)
    }

    private static func sendData(
        _ data: Data,
        on connection: NWConnection,
        isComplete: Bool
    ) async throws {
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            connection.send(
                content: data.isEmpty ? nil : data,
                contentContext: isComplete ? .finalMessage : .defaultMessage,
                isComplete: isComplete,
                completion: .contentProcessed { err in
                    if let err {
                        cont.resume(throwing: err)
                    } else {
                        cont.resume()
                    }
                }
            )
        }
    }

    private func sendSimpleError(status: String, on connection: NWConnection) {
        Self.sendSimpleErrorStatic(status: status, on: connection)
    }

    private static func sendSimpleErrorStatic(status: String, on connection: NWConnection) {
        let msg = "HTTP/1.1 \(status)\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"
        connection.send(
            content: Data(msg.utf8),
            contentContext: .finalMessage,
            isComplete: true,
            completion: .contentProcessed { _ in
                connection.cancel()
            }
        )
    }

    private static func withAlrYes(_ url: URL) -> URL {
        guard var comps = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return url }
        var items = comps.queryItems ?? []
        if !items.contains(where: { $0.name == "alr" }) {
            items.append(URLQueryItem(name: "alr", value: "yes"))
            comps.queryItems = items
        }
        return comps.url ?? url
    }
}
#endif
