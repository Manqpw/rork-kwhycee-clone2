import Foundation

/// Parsed harness HTTP request. Kept free of Network.framework so unit tests
/// can cover routing without binding a port.
nonisolated struct HostHTTPRequest: Sendable, Equatable {
    var method: String
    var path: String
    var query: [String: String]
    var body: String

    static func parse(_ raw: String) -> HostHTTPRequest? {
        let normalized = raw.replacingOccurrences(of: "\r\n", with: "\n")
        let parts = normalized.split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: false)
        guard let first = parts.first else { return nil }
        let tokens = first.split(separator: " ", omittingEmptySubsequences: true)
        guard tokens.count >= 2 else { return nil }
        let method = String(tokens[0]).uppercased()
        let target = String(tokens[1])
        let split = target.split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false)
        let path = String(split[0])
        var query: [String: String] = [:]
        if split.count == 2 {
            for pair in split[1].split(separator: "&") {
                let kv = pair.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
                let key = String(kv[0]).removingPercentEncoding ?? String(kv[0])
                let value = kv.count == 2 ? (String(kv[1]).removingPercentEncoding ?? String(kv[1])) : ""
                query[key] = value
            }
        }
        let body: String
        if parts.count == 2, let range = parts[1].range(of: "\n\n") {
            body = String(parts[1][range.upperBound...])
        } else {
            body = ""
        }
        return HostHTTPRequest(method: method, path: path, query: query, body: body)
    }
}

nonisolated enum HostHTTPControlOp: String, Sendable {
    case reload
    case back
    case forward
    case navigate
    case health
    case status
}
