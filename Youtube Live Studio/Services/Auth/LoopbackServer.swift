import Foundation
import Network
import AppKit

nonisolated enum LoopbackServer {
    struct Handle {
        let port: UInt16
        let redirectURI: String
        fileprivate let box: ListenerBox
    }

    /// Starts a local HTTP listener on 127.0.0.1:<ephemeral-port> and returns the redirect URI.
    /// Call `waitForCallback` with the returned handle to await the OAuth redirect.
    static func start(expectedPath: String) async throws -> Handle {
        try await withCheckedThrowingContinuation { continuation in
            let queue = DispatchQueue(label: "oauth.loopback.start")
            do {
                let listener = try NWListener(using: .tcp, on: NWEndpoint.Port(integerLiteral: 0))
                let box = ListenerBox(listener: listener)

                listener.stateUpdateHandler = { (state: NWListener.State) in
                    switch state {
                    case .ready:
                        guard let raw = listener.port?.rawValue else {
                            guard box.tryFinish() else { return }
                            listener.cancel()
                            continuation.resume(throwing: NSError(domain: "LoopbackServer", code: -1, userInfo: [NSLocalizedDescriptionKey: "Could not determine local OAuth callback port."]))
                            return
                        }
                        let port = UInt16(raw)
                        let handle = Handle(
                            port: port,
                            redirectURI: "http://127.0.0.1:\(port)\(expectedPath)",
                            box: box
                        )
                        continuation.resume(returning: handle)
                    case .failed(let err):
                        guard box.tryFinish() else { return }
                        listener.cancel()
                        continuation.resume(throwing: err)
                    default:
                        break
                    }
                }

                listener.newConnectionHandler = { (connection: NWConnection) in
                    // Hold connections until waitForCallback installs the real handler.
                    box.enqueue(connection)
                }

                listener.start(queue: queue)
            } catch {
                continuation.resume(throwing: error)
            }
        }
    }

    /// Opens the browser to `openURL` and waits for a single GET callback on the started listener.
    static func waitForCallback(handle: Handle, expectedPath: String, openURL: URL) async throws -> URL {
        try await withCheckedThrowingContinuation { continuation in
            let queue = DispatchQueue(label: "oauth.loopback.wait")
            let box = handle.box
            let listener = box.listener

            func finish(_ result: Result<URL, Error>) {
                guard box.tryFinish() else { return }
                listener.cancel()
                continuation.resume(with: result)
            }

            // Install handler for future connections.
            listener.newConnectionHandler = { (connection: NWConnection) in
                handleConnection(connection: connection, expectedPath: expectedPath) { url in
                    finish(.success(url))
                }
            }

            // Drain any connections that arrived before handler was installed.
            box.drain { connection in
                handleConnection(connection: connection, expectedPath: expectedPath) { url in
                    finish(.success(url))
                }
            }

            DispatchQueue.main.async {
                NSWorkspace.shared.open(openURL)
            }

            queue.asyncAfter(deadline: .now() + 300) {
                finish(.failure(NSError(domain: "LoopbackServer", code: -3, userInfo: [NSLocalizedDescriptionKey: "Sign-in timed out. Please try again."])))
            }
        }
    }

    private static func handleConnection(connection: NWConnection, expectedPath: String, completion: @escaping @Sendable (URL) -> Void) {
        connection.start(queue: .global())
        connection.receive(minimumIncompleteLength: 1, maximumLength: 16_384) { data, _, _, _ in
            let request = String(data: data ?? Data(), encoding: .utf8) ?? ""
            let firstLine = request.components(separatedBy: "\r\n").first ?? request.components(separatedBy: "\n").first ?? ""
            let parts = firstLine.split(separator: " ")
            let path = parts.count >= 2 ? String(parts[1]) : "/"

            var callbackURL = URLComponents()
            callbackURL.scheme = "http"
            callbackURL.host = "127.0.0.1"
            if let qIndex = path.firstIndex(of: "?") {
                callbackURL.path = String(path[..<qIndex])
                callbackURL.query = String(path[path.index(after: qIndex)...])
            } else {
                callbackURL.path = path
            }

            let ok = callbackURL.path == expectedPath
            let body = ok
                ? "<html><body style='font-family:-apple-system,sans-serif;padding:40px'><h2>Signed in</h2><p>You can return to YouTube Live Studio.</p><script>window.close()</script></body></html>"
                : "<html><body style='font-family:-apple-system,sans-serif;padding:40px'><h2>Not found</h2></body></html>"
            let response = "HTTP/1.1 \(ok ? "200 OK" : "404 Not Found")\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: \(body.utf8.count)\r\nConnection: close\r\n\r\n\(body)"

            connection.send(content: response.data(using: .utf8), completion: .contentProcessed { _ in
                connection.cancel()
                if ok, let url = callbackURL.url {
                    completion(url)
                }
            })
        }
    }
}

private final class ListenerBox: @unchecked Sendable {
    let listener: NWListener
    private let lock = NSLock()
    private var done = false
    private var pending: [NWConnection] = []

    init(listener: NWListener) { self.listener = listener }

    func tryFinish() -> Bool {
        lock.lock(); defer { lock.unlock() }
        if done { return false }
        done = true
        return true
    }

    func enqueue(_ conn: NWConnection) {
        lock.lock()
        let isDone = done
        if !isDone { pending.append(conn) }
        lock.unlock()
        if isDone { conn.cancel() }
    }

    func drain(_ handler: @escaping @Sendable (NWConnection) -> Void) {
        lock.lock()
        let conns = pending
        pending.removeAll()
        lock.unlock()
        for c in conns { handler(c) }
    }
}
