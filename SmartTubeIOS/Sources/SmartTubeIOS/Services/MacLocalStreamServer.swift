#if os(macOS)
import Foundation
import Network
import os

private let streamServerLog = Logger(subsystem: "com.void.smarttube.app", category: "MacLocalStreamServer")

// MARK: - MacLocalStreamServer

/// Lightweight loopback (`127.0.0.1`) HTTP/1.1 media & HLS playlist server for `MacGooglePlayerViewModel`.
///
/// Key guarantees:
/// 1. **Graceful TCP `FIN` (NO premature `NWConnection.cancel()` `TCP RST`):**
///    Sending `isComplete: true` with `.finalMessage` tells `Network.framework` to transmit
///    all buffered response bytes followed by a clean TCP `FIN`. Calling `connection.cancel()`
///    immediately after `.contentProcessed` sends an abortive `TCP RST` (`ECONNRESET` `-1005`)
///    that breaks WebKit/CoreMedia's initial `Range: bytes=0-1` media probe. Instead, we wait
///    for the client to close its end (or an idle timeout) before cleaning up.
/// 2. **No `alr=yes` poisoning:** Never appends `alr=yes` (which causes `googlevideo.com` to
///    return `200 OK text/plain` containing a redirect URL string instead of MP4 bytes), and
///    automatically follows `text/plain` URL bodies if an upstream URL ever includes `alr=yes`.
/// 3. **In-memory HLS `.m3u8` & Chrome HD Player hosting:** Serves audio-preserving single-height
///    HLS manifests (`1080p HD`, `720p HD`, `480p`, `360p`) and a 1080p/720p HD browser player
///    page when the user clicks "Open in Google Chrome".
final class MacLocalStreamServer: @unchecked Sendable {
    static let shared = MacLocalStreamServer()

    enum StreamEntry: Sendable {
        case localFile(URL)
        case remote(url: URL, userAgent: String, mimeType: String)
        case hlsManifest(String)
        case htmlPage(String)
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
        cfg.httpMaximumConnectionsPerHost = 12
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
        store(token: token, entry: .remote(url: Self.strippingAlrParam(url), userAgent: userAgent, mimeType: mimeType))
        return URL(string: "http://127.0.0.1:\(currentPort)/stream/\(token).\(ext)")
    }

    func registerHLSPlaylist(_ manifestContent: String) -> URL? {
        guard ensureRunningPort() > 0 else { return nil }
        let token = UUID().uuidString.lowercased()
        store(token: token, entry: .hlsManifest(manifestContent))
        return URL(string: "http://127.0.0.1:\(currentPort)/hls/\(token).m3u8")
    }

    func registerBrowserHDPlayerPage(title: String, videoURL: URL, audioURL: URL?) -> URL? {
        guard ensureRunningPort() > 0 else { return nil }
        let token = UUID().uuidString.lowercased()
        let escapedTitle = title
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
        let vStr = videoURL.absoluteString
        let aStr = audioURL?.absoluteString ?? ""
        let html = """
        <!DOCTYPE html>
        <html>
        <head>
        <meta charset="utf-8">
        <meta name="referrer" content="no-referrer">
        <title>\(escapedTitle)</title>
        <style>
          html, body { margin: 0; padding: 0; width: 100%; height: 100%; background: #000; overflow: hidden; }
          video { width: 100%; height: 100%; object-fit: contain; background: #000; outline: none; }
        </style>
        </head>
        <body>
        <video id="v" controls autoplay playsinline src="\(vStr)"></video>
        \(aStr.isEmpty ? "" : "<audio id=\"a\" autoplay src=\"\(aStr)\" style=\"display:none\"></audio>")
        <script>
        (function() {
          const v = document.getElementById('v');
          const a = document.getElementById('a');
          if (!a) return;
          v.addEventListener('play', () => a.play().catch(() => {}));
          v.addEventListener('pause', () => a.pause());
          v.addEventListener('seeking', () => { a.currentTime = v.currentTime; });
          v.addEventListener('ratechange', () => { a.playbackRate = v.playbackRate; });
          v.addEventListener('volumechange', () => { a.volume = v.volume; a.muted = v.muted; v.muted = true; });
          v.muted = true;
          setInterval(() => {
            if (!v.paused && Math.abs(v.currentTime - a.currentTime) > 0.1) {
              a.currentTime = v.currentTime;
            }
          }, 400);
        })();
        </script>
        </body>
        </html>
        """
        store(token: token, entry: .htmlPage(html))
        return URL(string: "http://127.0.0.1:\(currentPort)/watch/\(token).html")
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
        if entryOrder.count > 160 {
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

    @discardableResult
    func ensureRunningPort() -> UInt16 {
        let existing = currentPort
        if existing > 0 { return existing }
        startIfNeeded()
        for _ in 0..<50 {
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
        if method == "OPTIONS" {
            let cors = [
                "HTTP/1.1 204 No Content",
                "Access-Control-Allow-Origin: *",
                "Access-Control-Allow-Methods: GET, HEAD, OPTIONS",
                "Access-Control-Allow-Headers: Range, Content-Type",
                "Content-Length: 0",
                "Connection: close",
            ].joined(separator: "\r\n") + "\r\n\r\n"
            Task.detached(priority: .userInitiated) {
                try? await Self.sendData(Data(cors.utf8), on: connection, isComplete: true)
                Self.awaitGracefulPeerClose(connection)
            }
            return
        }

        let isHead = (method == "HEAD")
        guard method == "GET" || isHead else {
            Self.sendSimpleErrorStatic(status: "405 Method Not Allowed", on: connection)
            return
        }

        var rangeHeader: String?
        for line in lines.dropFirst() {
            if line.lowercased().hasPrefix("range:") {
                rangeHeader = line.dropFirst(6).trimmingCharacters(in: .whitespaces)
                break
            }
        }

        let cleanPath = rawPath.split(separator: "?").first.map(String.init) ?? rawPath
        let lastSegment = cleanPath.split(separator: "/").last.map(String.init) ?? ""
        let token = lastSegment.split(separator: ".").first.map(String.init) ?? lastSegment

        guard let entry = lookup(token: token) else {
            Self.sendSimpleErrorStatic(status: "404 Not Found", on: connection)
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
                    connection: connection,
                    redirectDepth: 0
                )
            }
        case .hlsManifest(let manifestText):
            Task.detached(priority: .userInitiated) {
                await Self.serveInMemoryPayload(
                    Data(manifestText.utf8),
                    contentType: "application/vnd.apple.mpegurl",
                    isHead: isHead,
                    connection: connection
                )
            }
        case .htmlPage(let htmlText):
            Task.detached(priority: .userInitiated) {
                await Self.serveInMemoryPayload(
                    Data(htmlText.utf8),
                    contentType: "text/html; charset=utf-8",
                    isHead: isHead,
                    connection: connection
                )
            }
        }
    }

    // MARK: - In-Memory Payload (HLS .m3u8 & Browser HD HTML)

    private static func serveInMemoryPayload(
        _ body: Data,
        contentType: String,
        isHead: Bool,
        connection: NWConnection
    ) async {
        let headers = [
            "HTTP/1.1 200 OK",
            "Content-Type: \(contentType)",
            "Content-Length: \(body.count)",
            "Access-Control-Allow-Origin: *",
            "Cache-Control: no-store",
            "Connection: close",
        ].joined(separator: "\r\n") + "\r\n\r\n"

        do {
            if isHead {
                try await sendData(Data(headers.utf8), on: connection, isComplete: true)
            } else {
                var full = Data(headers.utf8)
                full.append(body)
                try await sendData(full, on: connection, isComplete: true)
            }
            awaitGracefulPeerClose(connection)
        } catch {
            connection.cancel()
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
            try? await sendData(Data(errHdr.utf8), on: connection, isComplete: true)
            awaitGracefulPeerClose(connection)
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
            if isHead {
                try await sendData(Data(headerBlock.utf8), on: connection, isComplete: true)
                awaitGracefulPeerClose(connection)
                return
            }

            let handle = try FileHandle(forReadingFrom: fileURL)
            defer { try? handle.close() }
            try handle.seek(toOffset: UInt64(start))

            // Coalesce small byte-range probes (like WebKit CoreMedia's initial `bytes=0-1`)
            // into a single atomic TCP write + FIN for instantaneous 0-RTT response!
            if contentLength <= 65_536 {
                let body = (try handle.read(upToCount: Int(contentLength))) ?? Data()
                var packet = Data(headerBlock.utf8)
                packet.append(body)
                try await sendData(packet, on: connection, isComplete: true)
                awaitGracefulPeerClose(connection)
                return
            }

            try await sendData(Data(headerBlock.utf8), on: connection, isComplete: false)
            var remaining = contentLength
            let chunkSize = 262_144
            while remaining > 0 {
                let toRead = Int(min(Int64(chunkSize), remaining))
                guard let chunk = try handle.read(upToCount: toRead), !chunk.isEmpty else {
                    try await sendData(Data(), on: connection, isComplete: true)
                    break
                }
                remaining -= Int64(chunk.count)
                try await sendData(chunk, on: connection, isComplete: remaining <= 0)
            }
            awaitGracefulPeerClose(connection)
        } catch {
            connection.cancel()
        }
    }

    // MARK: - Remote YouTube CDN Stream Proxy (Forwards Range + Exact User-Agent)

    private static func serveRemoteStream(
        url: URL,
        userAgent: String,
        fallbackMime: String,
        rangeHeader: String?,
        isHead: Bool,
        connection: NWConnection,
        redirectDepth: Int
    ) async {
        var req = URLRequest(url: url)
        req.httpMethod = isHead ? "HEAD" : "GET"
        req.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        req.setValue("*/*", forHTTPHeaderField: "Accept")
        req.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
        if let rangeHeader, !rangeHeader.isEmpty {
            req.setValue(rangeHeader, forHTTPHeaderField: "Range")
        }

        do {
            try await ChunkedRemoteForwarder.stream(
                request: req,
                fallbackMime: fallbackMime,
                isHead: isHead,
                connection: connection
            )
            awaitGracefulPeerClose(connection)
        } catch let RedirectURLSignal.follow(nextURL) where redirectDepth < 3 {
            await serveRemoteStream(
                url: strippingAlrParam(nextURL),
                userAgent: userAgent,
                fallbackMime: fallbackMime,
                rangeHeader: rangeHeader,
                isHead: isHead,
                connection: connection,
                redirectDepth: redirectDepth + 1
            )
        } catch {
            connection.cancel()
        }
    }

    private enum RedirectURLSignal: Error {
        case follow(URL)
    }

    private final class ChunkedRemoteForwarder: NSObject, URLSessionDataDelegate, @unchecked Sendable {
        private let fallbackMime: String
        private let isHead: Bool
        private let connection: NWConnection
        private var continuation: CheckedContinuation<Void, Error>?
        private var isTextRedirectProbe = false
        private var redirectBuffer = Data()
        private var didFinish = false
        private let lock = NSLock()

        init(fallbackMime: String, isHead: Bool, connection: NWConnection) {
            self.fallbackMime = fallbackMime
            self.isHead = isHead
            self.connection = connection
        }

        static func stream(
            request: URLRequest,
            fallbackMime: String,
            isHead: Bool,
            connection: NWConnection
        ) async throws {
            let delegate = ChunkedRemoteForwarder(
                fallbackMime: fallbackMime,
                isHead: isHead,
                connection: connection
            )
            let cfg = URLSessionConfiguration.ephemeral
            cfg.timeoutIntervalForRequest = 20
            cfg.timeoutIntervalForResource = 7200
            let session = URLSession(configuration: cfg, delegate: delegate, delegateQueue: nil)
            defer { session.finishTasksAndInvalidate() }

            try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
                delegate.continuation = cont
                let task = session.dataTask(with: request)
                task.resume()
            }
        }

        private func finishOnce(_ result: Result<Void, Error>) {
            lock.lock()
            guard !didFinish, let cont = continuation else {
                lock.unlock()
                return
            }
            didFinish = true
            continuation = nil
            lock.unlock()
            cont.resume(with: result)
        }

        func urlSession(
            _ session: URLSession,
            dataTask: URLSessionDataTask,
            didReceive response: URLResponse,
            completionHandler: @escaping (URLSession.ResponseDisposition) -> Void
        ) {
            guard let http = response as? HTTPURLResponse else {
                completionHandler(.cancel)
                finishOnce(.failure(URLError(.badServerResponse)))
                return
            }
            let rawMime = http.value(forHTTPHeaderField: "Content-Type") ?? fallbackMime
            let cleanMime = rawMime.split(separator: ";").first.map(String.init)?
                .trimmingCharacters(in: .whitespaces) ?? fallbackMime

            if http.statusCode == 200 && cleanMime.lowercased() == "text/plain" {
                isTextRedirectProbe = true
                completionHandler(.allow)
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
            let headerBlock = Data((headers.joined(separator: "\r\n") + "\r\n\r\n").utf8)

            if isHead || code >= 400 {
                connection.send(content: headerBlock, isComplete: true, completion: .contentProcessed { [weak self] err in
                    if let err {
                        self?.finishOnce(.failure(err))
                    } else {
                        self?.finishOnce(.success(()))
                    }
                })
                completionHandler(.cancel)
                return
            }

            connection.send(content: headerBlock, isComplete: false, completion: .contentProcessed { [weak self] err in
                if let err {
                    dataTask.cancel()
                    self?.finishOnce(.failure(err))
                }
            })
            completionHandler(.allow)
        }

        func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
            if isTextRedirectProbe {
                if redirectBuffer.count < 4096 {
                    redirectBuffer.append(data)
                }
                return
            }
            connection.send(content: data, isComplete: false, completion: .contentProcessed { [weak self] err in
                if let err {
                    dataTask.cancel()
                    self?.finishOnce(.failure(err))
                }
            })
        }

        func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
            if isTextRedirectProbe {
                if let textURL = String(data: redirectBuffer, encoding: .utf8)?
                    .trimmingCharacters(in: .whitespacesAndNewlines),
                    textURL.hasPrefix("https://"),
                    let nextURL = URL(string: textURL)
                {
                    finishOnce(.failure(RedirectURLSignal.follow(nextURL)))
                    return
                }
            }
            if let error {
                finishOnce(.failure(error))
                return
            }
            connection.send(content: Data(), isComplete: true, completion: .contentProcessed { [weak self] err in
                if let err {
                    self?.finishOnce(.failure(err))
                } else {
                    self?.finishOnce(.success(()))
                }
            })
        }
    }

    // MARK: - Helpers

    /// Waits for the peer (`WebKit`/`CoreMedia`/browser) to read our `FIN` and close its half
    /// before calling `connection.cancel()`, preventing abortive `TCP RST` (`ECONNRESET`).
    private static func awaitGracefulPeerClose(_ connection: NWConnection) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 4096) { _, _, isComplete, error in
            if isComplete || error != nil {
                connection.cancel()
            }
        }
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 20) {
            connection.cancel()
        }
    }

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

    private static func sendSimpleErrorStatic(status: String, on connection: NWConnection) {
        let msg = "HTTP/1.1 \(status)\r\nAccess-Control-Allow-Origin: *\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"
        connection.send(
            content: Data(msg.utf8),
            contentContext: .finalMessage,
            isComplete: true,
            completion: .contentProcessed { _ in
                awaitGracefulPeerClose(connection)
            }
        )
    }

    private static func strippingAlrParam(_ url: URL) -> URL {
        guard var comps = URLComponents(url: url, resolvingAgainstBaseURL: false),
            let items = comps.queryItems,
            items.contains(where: { $0.name == "alr" })
        else { return url }
        comps.queryItems = items.filter { $0.name != "alr" }
        return comps.url ?? url
    }
}
#endif
