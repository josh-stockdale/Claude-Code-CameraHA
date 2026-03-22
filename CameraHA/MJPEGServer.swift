import Foundation
import Network

/// A minimal HTTP server that streams MJPEG video to multiple simultaneous clients.
///
/// - `GET /stream` — returns a `multipart/x-mixed-replace` MJPEG stream
/// - `GET /`       — returns a simple HTML page embedding the stream
/// - All other paths return 404
final class MJPEGServer: ObservableObject {

    // MARK: - Published state

    @Published private(set) var isRunning = false
    @Published private(set) var clientCount = 0
    @Published private(set) var port: UInt16 = 8080
    @Published private(set) var errorMessage: String?

    // MARK: - Private

    private let boundary = "CameraHABoundary"
    private var listener: NWListener?
    private var clients: [ObjectIdentifier: StreamClient] = [:]
    private var latestFrame: Data?

    /// All server state mutations happen on this queue.
    private let queue = DispatchQueue(label: "com.cameraha.server", qos: .userInitiated)

    // MARK: - Stream client

    private final class StreamClient {
        let connection: NWConnection
        var sendInProgress = false
        var pendingFrame: Data?

        init(_ connection: NWConnection) {
            self.connection = connection
        }
    }

    // MARK: - Public API

    func start(preferredPort: UInt16 = 8080) {
        queue.async { [weak self] in self?._start(port: preferredPort) }
    }

    func stop() {
        queue.async { [weak self] in
            guard let self else { return }
            self.listener?.cancel()
            self.listener = nil
            for (_, client) in self.clients {
                client.connection.cancel()
            }
            self.clients.removeAll()
            DispatchQueue.main.async {
                self.isRunning = false
                self.clientCount = 0
            }
        }
    }

    /// Call from any queue with the latest JPEG frame. Slow clients drop frames automatically.
    func sendFrame(_ data: Data) {
        queue.async { [weak self] in
            guard let self else { return }
            self.latestFrame = data
            for (_, client) in self.clients {
                self.enqueue(data, for: client)
            }
        }
    }

    // MARK: - Internal start

    private func _start(port: UInt16) {
        let params = NWParameters.tcp
        params.allowLocalEndpointReuse = true
        // Disable Nagle's algorithm so each frame is sent to the network immediately
        // without waiting to coalesce with other small packets.
        if let tcp = params.defaultProtocolStack.transportProtocol as? NWProtocolTCP.Options {
            tcp.noDelay = true
        }

        guard let listenerPort = NWEndpoint.Port(rawValue: port),
              let listener = try? NWListener(using: params, on: listenerPort) else {
            DispatchQueue.main.async { self.errorMessage = "Failed to bind port \(port)" }
            return
        }

        self.listener = listener

        listener.stateUpdateHandler = { [weak self] state in
            guard let self else { return }
            switch state {
            case .ready:
                let actualPort = self.listener?.port?.rawValue ?? port
                DispatchQueue.main.async {
                    self.port = actualPort
                    self.isRunning = true
                    self.errorMessage = nil
                }
            case .failed(let error):
                DispatchQueue.main.async {
                    self.isRunning = false
                    self.errorMessage = error.localizedDescription
                }
                listener.cancel()
            default:
                break
            }
        }

        listener.newConnectionHandler = { [weak self] connection in
            self?.queue.async { self?.accept(connection) }
        }

        listener.start(queue: queue)
    }

    // MARK: - Connection handling

    private func accept(_ nwConnection: NWConnection) {
        let client = StreamClient(nwConnection)

        nwConnection.stateUpdateHandler = { [weak self] state in
            switch state {
            case .cancelled, .failed:
                self?.queue.async { self?.remove(client) }
            default:
                break
            }
        }

        nwConnection.start(queue: queue)

        // Read the HTTP request (one receive is enough; we never pipeline)
        nwConnection.receive(minimumIncompleteLength: 1, maximumLength: 8192) { [weak self] data, _, _, error in
            guard let self else { return }
            // Already on self.queue because nwConnection was started on it
            guard error == nil, let data = data, !data.isEmpty else {
                nwConnection.cancel()
                return
            }
            self.route(client: client, requestData: data)
        }
    }

    private func route(client: StreamClient, requestData: Data) {
        let request = String(data: requestData, encoding: .utf8) ?? ""
        let firstLine = request.components(separatedBy: "\r\n").first ?? ""
        let parts = firstLine.split(separator: " ", maxSplits: 2)
        let path = parts.count >= 2 ? String(parts[1]) : "/"

        // Strip query string if any ("/stream?foo=bar" → "/stream")
        let cleanPath = path.components(separatedBy: "?")[0]

        switch cleanPath {
        case "/":
            sendHTML(to: client)
        case "/stream":
            beginStream(client: client)
        case "/snapshot", "/still", "/jpeg":
            sendSnapshot(to: client)
        default:
            send404(to: client)
        }
    }

    // MARK: - HTTP responses

    private func sendHTML(to client: StreamClient) {
        let html = """
        <!DOCTYPE html>
        <html>
        <head>
          <meta charset="utf-8">
          <meta name="viewport" content="width=device-width, initial-scale=1">
          <title>CameraHA</title>
          <style>
            * { margin: 0; padding: 0; box-sizing: border-box; }
            body { background: #000; display: flex; align-items: center;
                   justify-content: center; height: 100vh; }
            img  { max-width: 100%; max-height: 100vh; object-fit: contain; }
          </style>
        </head>
        <body><img src="/stream" alt="Camera stream"></body>
        </html>
        """
        let body = Data(html.utf8)
        let header = "HTTP/1.1 200 OK\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: \(body.count)\r\nConnection: close\r\n\r\n"
        var response = Data(header.utf8)
        response.append(body)
        client.connection.send(content: response, completion: .contentProcessed { _ in
            client.connection.cancel()
        })
    }

    private func beginStream(client: StreamClient) {
        // HTTP/1.1 with Transfer-Encoding: chunked — the correct way to stream an
        // indefinitely-long response over HTTP/1.1. Each MJPEG frame is wrapped as a
        // single chunk (size prefix + data + CRLF). aiohttp (used by HA) handles chunked
        // encoding reliably: it reads each chunk size, delivers exactly that many bytes
        // to the application, then loops. Browsers also support this transparently.
        let header = "HTTP/1.1 200 OK\r\n"
            + "Content-Type: multipart/x-mixed-replace; boundary=\(boundary)\r\n"
            + "Transfer-Encoding: chunked\r\n"
            + "Cache-Control: no-store, no-cache, must-revalidate\r\n"
            + "Pragma: no-cache\r\n"
            + "Access-Control-Allow-Origin: *\r\n"
            + "\r\n"
        client.connection.send(content: Data(header.utf8), completion: .contentProcessed { [weak self] error in
            guard error == nil else { client.connection.cancel(); return }
            self?.queue.async {
                let key = ObjectIdentifier(client.connection)
                self?.clients[key] = client
                self?.updateClientCount()
                if let frame = self?.latestFrame {
                    self?.sendNow(frame, to: client)
                }
            }
        })
    }

    private func send404(to client: StreamClient) {
        let response = "HTTP/1.1 404 Not Found\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"
        client.connection.send(content: Data(response.utf8), completion: .contentProcessed { _ in
            client.connection.cancel()
        })
    }

    /// Returns a single JPEG snapshot — used by HA Generic Camera `still_image_url`.
    private func sendSnapshot(to client: StreamClient) {
        guard let jpeg = latestFrame else {
            // No frame yet — return a minimal 1×1 JPEG placeholder
            let header = "HTTP/1.1 503 Service Unavailable\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"
            client.connection.send(content: Data(header.utf8), completion: .contentProcessed { _ in
                client.connection.cancel()
            })
            return
        }
        let header = "HTTP/1.1 200 OK\r\n"
            + "Content-Type: image/jpeg\r\n"
            + "Content-Length: \(jpeg.count)\r\n"
            + "Cache-Control: no-store, no-cache\r\n"
            + "Access-Control-Allow-Origin: *\r\n"
            + "Connection: close\r\n"
            + "\r\n"
        var response = Data(header.utf8)
        response.append(jpeg)
        client.connection.send(content: response, completion: .contentProcessed { _ in
            client.connection.cancel()
        })
    }

    // MARK: - Frame delivery

    private func enqueue(_ data: Data, for client: StreamClient) {
        if client.sendInProgress {
            client.pendingFrame = data   // overwrite; old frame dropped
        } else {
            sendNow(data, to: client)
        }
    }

    private func sendNow(_ data: Data, to client: StreamClient) {
        client.sendInProgress = true
        let frame = buildFrameData(data)
        client.connection.send(content: frame, completion: .contentProcessed { [weak self] error in
            self?.queue.async {
                client.sendInProgress = false
                if error != nil {
                    self?.remove(client)
                    return
                }
                if let next = client.pendingFrame {
                    client.pendingFrame = nil
                    self?.sendNow(next, to: client)
                }
            }
        })
    }

    private func buildFrameData(_ jpeg: Data) -> Data {
        // Build the MJPEG multipart part.
        let partHeader = "--\(boundary)\r\nContent-Type: image/jpeg\r\nContent-Length: \(jpeg.count)\r\n\r\n"
        var payload = Data(partHeader.utf8)
        payload.append(jpeg)
        payload.append(Data("\r\n".utf8))

        // Wrap as one HTTP/1.1 chunk: [hex_size CRLF] [payload] [CRLF]
        // The chunk framing is stripped by the HTTP client before delivery to the app,
        // so the MJPEG parser sees only the raw multipart bytes.
        var data = Data(String(format: "%x\r\n", payload.count).utf8)
        data.append(payload)
        data.append(Data("\r\n".utf8))
        return data
    }

    // MARK: - Client bookkeeping

    private func remove(_ client: StreamClient) {
        let key = ObjectIdentifier(client.connection)
        clients.removeValue(forKey: key)
        client.connection.cancel()
        updateClientCount()
    }

    private func updateClientCount() {
        let count = clients.count
        DispatchQueue.main.async { self.clientCount = count }
    }
}
