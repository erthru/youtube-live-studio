import Foundation
import Network
import AppKit

nonisolated enum LoopbackServer {
    static func availablePort() throws -> UInt16 {
        let listener = try NWListener(using: .tcp, on: NWEndpoint.Port(integerLiteral: 0))
        let queue = DispatchQueue(label: "oauth.port")
        let sem = DispatchSemaphore(value: 0)
        let box = PortBox()

        listener.stateUpdateHandler = { (state: NWListener.State) in
            switch state {
            case .ready:
                if let p = listener.port { box.value = UInt16(p.rawValue) }
                sem.signal()
            case .failed:
                sem.signal()
            default:
                break
            }
        }
        listener.newConnectionHandler = { (conn: NWConnection) in conn.cancel() }
        listener.start(queue: queue)
        _ = sem.wait(timeout: .now() + 2)
        listener.cancel()
        guard let port = box.value else {
            throw NSError(domain: "LoopbackServer", code: -1, userInfo: [NSLocalizedDescriptionKey: "Could not find a free local port for OAuth callback."])
        }
        return port
    }

    /// Opens the browser to `openURL` and waits for a single GET callback on 127.0.0.1:port.
    static func waitForCallback(port: UInt16, expectedPath: String, openURL: URL) async throws -> URL {
        try await withCheckedThrowingContinuation { continuation in
            let queue = DispatchQueue(label: "oauth.loopback")
            do {
                let params = NWParameters.tcp
                guard let nwPort = NWEndpoint.Port(rawValue: port) else {
                    continuation.resume(throwing: NSError(domain: "LoopbackServer", code: -2, userInfo: [NSLocalizedDescriptionKey: "Invalid port"]))
                    return
                }
                let listener = try NWListener(using: params, on: nwPort)
                let state = CallbackState()

                listener.stateUpdateHandler = { (st: NWListener.State) in
                    switch st {
                    case .ready:
                        DispatchQueue.main.async {
                            NSWorkspace.shared.open(openURL)
                        }
                    case .failed(let err):
                        guard state.tryFinish() else { return }
                        listener.cancel()
                        continuation.resume(throwing: err)
                    default:
                        break
                    }
                }

                listener.newConnectionHandler = { (connection: NWConnection) in
                    handle(connection: connection, expectedPath: expectedPath) { url in
                        guard state.tryFinish() else { return }
                        listener.cancel()
                        continuation.resume(returning: url)
                    }
                }

                listener.start(queue: queue)

                // Timeout after 5 minutes.
                queue.asyncAfter(deadline: .now() + 300) {
                    guard state.tryFinish() else { return }
                    listener.cancel()
                    continuation.resume(throwing: NSError(domain: "LoopbackServer", code: -3, userInfo: [NSLocalizedDescriptionKey: "Sign-in timed out. Please try again."]))
                }
            } catch {
                continuation.resume(throwing: error)
            }
        }
    }

    private static func handle(connection: NWConnection, expectedPath: String, completion: @escaping @Sendable (URL) -> Void) {
        connection.start(queue: .global())
        connection.receive(minimumIncompleteLength: 1, maximumLength: 16_384) { data, _, _, _ in
            let request = String(data: data ?? Data(), encoding: .utf8) ?? ""
            let firstLine = request.components(separatedBy: "\r\n").first ?? request.components(separatedBy: "\n").first ?? ""
            // Example: GET /oauth2redirect?code=...&state=... HTTP/1.1
            let parts = firstLine.split(separator: " ")
            let path = parts.count >= 2 ? String(parts[1]) : "/"

            var callbackURL = URLComponents()
            callbackURL.scheme = "http"
            callbackURL.host = "127.0.0.1"
            // path may include query
            if let qIndex = path.firstIndex(of: "?") {
                callbackURL.path = String(path[..<qIndex])
                callbackURL.query = String(path[path.index(after: qIndex)...])
            } else {
                callbackURL.path = path
            }

            let ok = callbackURL.path == expectedPath
            let body = ok
                ? "<html><body style='font-family:-apple-system,sans-serif;padding:40px'><h2>Signed in</h2><p>You can return to YouTube Live Studio.</p></body></html>"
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

private final class CallbackState: @unchecked Sendable {
    private let lock = NSLock()
    private var done = false
    func tryFinish() -> Bool {
        lock.lock(); defer { lock.unlock() }
        if done { return false }
        done = true
        return true
    }
}

private final class PortBox: @unchecked Sendable {
    var value: UInt16?
}
