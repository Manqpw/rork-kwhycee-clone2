import Foundation
import Network

/// Experimental read-only LAN server for Linux harness scripts (`curl` / Python).
/// Serves JSONL events and a live status snapshot. No mutating endpoints.
@MainActor
final class HostDiagnosticsHTTPServer {
    private weak var hub: HostTelemetryHub?
    private var listener: NWListener?
    private let queue = DispatchQueue(label: "app.rork.kwhyceelive.host-http", qos: .utility)

    init(hub: HostTelemetryHub) {
        self.hub = hub
    }

    func start(port: UInt16) {
        stop()
        guard let nwPort = NWEndpoint.Port(rawValue: port) else { return }
        do {
            let params = NWParameters.tcp
            params.allowLocalEndpointReuse = true
            let listener = try NWListener(using: params, on: nwPort)
            listener.service = NWListener.Service(type: "_kestrelhost._tcp")
            listener.stateUpdateHandler = { state in
                if case .failed(let error) = state {
                    Task { @MainActor [weak self] in
                        self?.hub?.record(
                            .harness,
                            code: "http_fail",
                            message: "Host HTTP listener failed",
                            fields: ["error": "\(error)"]
                        )
                    }
                }
            }
            listener.newConnectionHandler = { [weak self] connection in
                guard let self else { return }
                Task { @MainActor in
                    self.handle(connection)
                }
            }
            self.listener = listener
            listener.start(queue: queue)
            hub?.record(.harness, code: "http_listen", message: "Host HTTP listening", fields: ["port": "\(port)"])
        } catch {
            hub?.record(.harness, code: "http_start_err", message: "Could not start host HTTP", fields: ["error": "\(error)"])
        }
    }

    func stop() {
        listener?.cancel()
        listener = nil
    }

    private func handle(_ connection: NWConnection) {
        connection.start(queue: queue)
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { [weak self] data, _, _, _ in
            guard let self else { return }
            Task { @MainActor in
                let request = data.flatMap { String(data: $0, encoding: .utf8) } ?? ""
                let response = self.route(request)
                connection.send(content: response.data(using: .utf8), completion: .contentProcessed { _ in
                    connection.cancel()
                })
            }
        }
    }

    private func route(_ request: String) -> String {
        let line = request.split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init) ?? ""
        let parts = line.split(separator: " ", omittingEmptySubsequences: true)
        let path = parts.count >= 2 ? String(parts[1]) : "/"
        let hub = hub ?? HostTelemetryHub.shared

        switch path {
        case "/health":
            return httpResponse(200, body: "ok\n", contentType: "text/plain")
        case "/v1/status":
            let payload = hub.snapshotStatus()
            guard let data = try? JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys]),
                  let text = String(data: data, encoding: .utf8) else {
                return httpResponse(500, body: "{\"error\":\"encode\"}\n", contentType: "application/json")
            }
            return httpResponse(200, body: text + "\n", contentType: "application/json")
        case "/v1/events.jsonl":
            return httpResponse(200, body: hub.exportRingJSONL() + "\n", contentType: "application/x-ndjson")
        case "/v1/events":
            if let data = hub.exportRingJSON(), let text = String(data: data, encoding: .utf8) {
                return httpResponse(200, body: text + "\n", contentType: "application/json")
            }
            return httpResponse(500, body: "[]\n", contentType: "application/json")
        default:
            return httpResponse(
                404,
                body: "{\"error\":\"not_found\",\"paths\":[\"/health\",\"/v1/status\",\"/v1/events\",\"/v1/events.jsonl\"]}\n",
                contentType: "application/json"
            )
        }
    }

    private func httpResponse(_ status: Int, body: String, contentType: String) -> String {
        let statusText = status == 200 ? "OK" : (status == 404 ? "Not Found" : "Error")
        return """
        HTTP/1.1 \(status) \(statusText)\r
        Content-Type: \(contentType); charset=utf-8\r
        Connection: close\r
        Content-Length: \(body.utf8.count)\r
        \r
        \(body)
        """
    }
}