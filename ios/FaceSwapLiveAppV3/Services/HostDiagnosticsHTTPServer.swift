import Foundation
import Network

/// Experimental LAN/USB server for Linux harness scripts (`curl` / Python).
/// Observation is GET-only. Control is POST `/v1/control` and only runs while
/// the harness policy is on. Nothing here injects page-world script.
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
            // Loopback only. USB `usbmux forward` reaches this port on the
            // phone. LAN peers cannot reload or navigate the browser.
            params.requiredInterfaceType = .loopback
            let listener = try NWListener(using: params, on: nwPort)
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
        receive(connection, buffer: Data())
    }

    private func receive(_ connection: NWConnection, buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { [weak self] data, _, isComplete, _ in
            guard let self else { return }
            var next = buffer
            if let data { next.append(data) }
            if Self.requestIsComplete(next) || isComplete || next.count >= 65_536 {
                Task { @MainActor in
                    let request = String(data: next, encoding: .utf8) ?? ""
                    let response = await self.route(request)
                    connection.send(content: response.data(using: .utf8), completion: .contentProcessed { _ in
                        connection.cancel()
                    })
                }
                return
            }
            Task { @MainActor in
                self.receive(connection, buffer: next)
            }
        }
    }

    /// True once headers ended and the body matches Content-Length, or the
    /// request has no body.
    nonisolated static func requestIsComplete(_ data: Data) -> Bool {
        guard let text = String(data: data, encoding: .utf8) else { return false }
        guard let headerEnd = text.range(of: "\r\n\r\n") ?? text.range(of: "\n\n") else { return false }
        let headers = String(text[..<headerEnd.lowerBound])
        let body = String(text[headerEnd.upperBound...])
        let lengthLine = headers.split(whereSeparator: \.isNewline).first { line in
            line.lowercased().hasPrefix("content-length:")
        }
        guard let lengthLine else { return true }
        let raw = lengthLine.split(separator: ":", maxSplits: 1).last?
            .trimmingCharacters(in: .whitespaces) ?? "0"
        let needed = Int(raw) ?? 0
        return body.utf8.count >= needed
    }

    func route(_ raw: String) async -> String {
        guard let request = HostHTTPRequest.parse(raw) else {
            return httpResponse(400, body: "{\"error\":\"bad_request\"}\n", contentType: "application/json")
        }
        let hub = hub ?? HostTelemetryHub.shared

        if request.method == "GET" {
            switch request.path {
            case "/health":
                return httpResponse(200, body: "ok\n", contentType: "text/plain")
            case "/v1/status":
                return jsonStatus(hub.snapshotStatus())
            case "/v1/events.jsonl":
                let limit = request.query["limit"].flatMap(Int.init)
                let events = hub.events(limit: limit)
                let encoder = JSONEncoder()
                encoder.outputFormatting = [.sortedKeys]
                let lines = events.compactMap { event -> String? in
                    guard let data = try? encoder.encode(event) else { return nil }
                    return String(data: data, encoding: .utf8)
                }.joined(separator: "\n")
                return httpResponse(200, body: lines + "\n", contentType: "application/x-ndjson")
            case "/v1/events":
                let limit = request.query["limit"].flatMap(Int.init)
                if let data = try? JSONEncoder().encode(hub.events(limit: limit)),
                   let text = String(data: data, encoding: .utf8) {
                    return httpResponse(200, body: text + "\n", contentType: "application/json")
                }
                return httpResponse(500, body: "[]\n", contentType: "application/json")
            case "/v1/snapshot":
                let payload: [String: Any] = [
                    "status": hub.snapshotStatus(),
                    "events": hub.ring.map { event -> [String: Any] in
                        var row: [String: Any] = [
                            "id": event.id.uuidString,
                            "t": event.t,
                            "cat": event.cat,
                            "code": event.code,
                            "msg": event.msg,
                        ]
                        if let fields = event.fields { row["fields"] = fields }
                        return row
                    },
                ]
                guard let data = try? JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys]),
                      let text = String(data: data, encoding: .utf8) else {
                    return httpResponse(500, body: "{\"error\":\"encode\"}\n", contentType: "application/json")
                }
                return httpResponse(200, body: text + "\n", contentType: "application/json")
            default:
                return httpResponse(
                    404,
                    body: "{\"error\":\"not_found\",\"paths\":[\"/health\",\"/v1/status\",\"/v1/events\",\"/v1/events.jsonl\",\"/v1/snapshot\",\"POST /v1/control\"]}\n",
                    contentType: "application/json"
                )
            }
        }

        if request.method == "POST", request.path == "/v1/control" {
            let parsed = parseControl(request)
            guard let op = parsed.op else {
                return httpResponse(400, body: "{\"error\":\"unknown_op\"}\n", contentType: "application/json")
            }
            let result = await hub.runControl(op, args: parsed.args)
            return jsonStatus(result)
        }

        return httpResponse(405, body: "{\"error\":\"method_not_allowed\"}\n", contentType: "application/json")
    }

    private func parseControl(_ request: HostHTTPRequest) -> (op: HostHTTPControlOp?, args: [String: String]) {
        var args = request.query
        if let data = request.body.data(using: .utf8),
           let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            for (key, value) in json {
                args[key] = "\(value)"
            }
        }
        let name = args["op"] ?? ""
        return (HostHTTPControlOp(rawValue: name), args)
    }

    private func jsonStatus(_ payload: [String: String]) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys]),
              let text = String(data: data, encoding: .utf8) else {
            return httpResponse(500, body: "{\"error\":\"encode\"}\n", contentType: "application/json")
        }
        return httpResponse(200, body: text + "\n", contentType: "application/json")
    }

    private func httpResponse(_ status: Int, body: String, contentType: String) -> String {
        let statusText: String
        switch status {
        case 200: statusText = "OK"
        case 400: statusText = "Bad Request"
        case 404: statusText = "Not Found"
        case 405: statusText = "Method Not Allowed"
        default: statusText = "Error"
        }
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
