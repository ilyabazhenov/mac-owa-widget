import Foundation
import Network

struct LANRequest: Sendable {
    let path: String
    let authorization: String?
    let body: Data

    enum Failure: Error { case invalid, method }

    static func parse(_ data: Data, host: String) throws -> Self? {
        guard let separator = data.range(of: Data("\r\n\r\n".utf8)) else {
            if data.count > 16384 { throw Failure.invalid }
            return nil
        }
        guard separator.lowerBound <= 16384,
              let head = String(data: data[..<separator.lowerBound], encoding: .ascii) else { throw Failure.invalid }
        let lines = head.components(separatedBy: "\r\n")
        let parts = lines[0].components(separatedBy: " ")
        guard parts.count == 3, parts[2] == "HTTP/1.1" else { throw Failure.invalid }
        guard parts[0] == "POST" else { throw Failure.method }
        let path = ["/mcp?codemode=false", "/mcp?codemode=true"].contains(parts[1]) ? "/mcp" : parts[1]
        guard ["/pair", "/pair/status", "/probe", "/mcp"].contains(path) else { throw Failure.invalid }
        var fields = [String: String]()
        for line in lines.dropFirst() {
            guard let index = line.firstIndex(of: ":") else { throw Failure.invalid }
            let key = line[..<index].lowercased()
            guard !key.isEmpty, key.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "-" }),
                  fields[key] == nil, !["origin","forwarded","transfer-encoding","upgrade"].contains(key),
                  !key.hasPrefix("x-forwarded-") else { throw Failure.invalid }
            fields[key] = line[line.index(after: index)...].trimmingCharacters(in: .whitespaces)
        }
        guard fields["host"] == "\(host):8805",
              fields["content-type"]?.lowercased().components(separatedBy: ";").first == "application/json",
              let raw = fields["content-length"], raw.allSatisfy(\.isNumber),
              let length = Int(raw), length > 0, length <= (path == "/mcp" ? 9 * 1024 * 1024 : 512),
              data.count - separator.upperBound <= length else { throw Failure.invalid }
        guard data.count - separator.upperBound == length else { return nil }
        return Self(path: path, authorization: fields["authorization"], body: Data(data.suffix(length)))
    }
}

struct LANResponse: Sendable {
    let status: Int
    let body: Data

    init(_ status: Int, _ body: Data = Data()) {
        self.status = status
        self.body = body
    }

    var wire: Data {
        let reason = [200:"OK", 202:"Accepted", 400:"Bad Request", 401:"Unauthorized", 403:"Forbidden", 405:"Method Not Allowed"][status] ?? "Error"
        let allow = status == 405 ? "Allow: POST\r\n" : ""
        return Data("HTTP/1.1 \(status) \(reason)\r\n\(allow)Content-Type: application/json\r\nCache-Control: no-store\r\nConnection: close\r\nContent-Length: \(body.count)\r\n\r\n".utf8) + body
    }
}

@MainActor
final class LANListener {
    typealias Route = @MainActor (LANRequest, String) async -> LANResponse
    let host: String
    let route: Route
    private let listener: NWListener
    private var connections = [UUID: NWConnection]()
    private var reading = [UUID: Data]()
    private(set) var ready = false
    private(set) var failed = false

    init(host: String, admit: @escaping @MainActor (String) -> Bool, route: @escaping Route) throws {
        self.host = host
        self.route = route
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: NWEndpoint.Host(host), port: 8805)
        listener = try NWListener(using: parameters)
        listener.stateUpdateHandler = { [weak self] state in
            Task { @MainActor in
                guard let self else { return }
                self.ready = state == .ready
                if case .failed = state { self.failed = true }
            }
        }
        listener.newConnectionHandler = { [weak self] connection in
            Task { @MainActor in
                guard let self, self.connections.count < 6,
                      case .hostPort(.ipv4(let ip), _) = connection.endpoint else { connection.cancel(); return }
                let peer = ip.rawValue.map(String.init).joined(separator: ".")
                guard admit(peer) else { connection.cancel(); return }
                let id = UUID()
                self.connections[id] = connection
                self.reading[id] = Data()
                connection.start(queue: .global())
                self.receive(id, from: peer)
                Task { [weak self] in
                    try? await Task.sleep(for: .seconds(15))
                    if self?.reading[id] != nil { self?.close(id) }
                }
            }
        }
        listener.start(queue: .global())
    }

    func stop() {
        listener.cancel()
        for id in Array(connections.keys) { close(id) }
    }

    private func close(_ id: UUID) {
        reading[id] = nil
        connections.removeValue(forKey: id)?.cancel()
    }

    private func receive(_ id: UUID, from peer: String) {
        connections[id]?.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] chunk, _, end, error in
            Task { @MainActor in
                guard let self, let conn = self.connections[id] else { return }
                guard let chunk, error == nil else { self.close(id); return }
                self.reading[id]?.append(chunk)
                guard let buffer = self.reading[id] else { return }
                let response: LANResponse
                do {
                    guard let request = try LANRequest.parse(buffer, host: self.host) else {
                        if end { self.close(id) } else { self.receive(id, from: peer) }
                        return
                    }
                    self.reading[id] = nil
                    response = await self.route(request, peer)
                } catch LANRequest.Failure.method { response = LANResponse(405) }
                catch { response = LANResponse(400) }
                conn.send(content: response.wire, completion: .contentProcessed { [weak self] _ in
                    Task { @MainActor in self?.close(id) }
                })
                Task { [weak self] in
                    try? await Task.sleep(for: .seconds(15))
                    self?.close(id)
                }
            }
        }
    }
}
