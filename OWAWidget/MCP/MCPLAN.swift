import CryptoKit
import Foundation
import Network

struct LANConfig: Codable, Equatable, Sendable {
    var hosts = [String]()
    var peer = ""
    var digest: String?
    var expires = Date.distantPast
    var mail = false

    static func addresses(_ input: String) -> [String]? {
        let items = input.components(separatedBy: ",").map { $0.trimmingCharacters(in: .whitespaces) }
        guard items.count <= 8, Set(items).count == items.count else { return nil }
        for item in items {
            guard let ip = IPv4Address(item), !item.contains("%") else { return nil }
            let bytes = Array(ip.rawValue)
            guard bytes.map(String.init).joined(separator: ".") == item,
                  bytes[0] == 10 || (bytes[0] == 172 && (16...31).contains(bytes[1])) ||
                  (bytes[0] == 192 && bytes[1] == 168) else { return nil }
        }
        return items
    }

    static func localAddresses() -> [String] {
        var result = [String]()
        var head: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&head) == 0, let head else { return [] }
        defer { freeifaddrs(head) }
        var node: UnsafeMutablePointer<ifaddrs>? = head
        while let current = node {
            node = current.pointee.ifa_next
            guard let address = current.pointee.ifa_addr, address.pointee.sa_family == AF_INET,
                  current.pointee.ifa_flags & UInt32(IFF_UP) != 0 else { continue }
            let ip = address.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { $0.pointee.sin_addr }
            let host = dotted(ip)
            if addresses(host) == [host], !result.contains(host) { result.append(host) }
        }
        return result
    }

    private static func dotted(_ ip: in_addr) -> String {
        withUnsafeBytes(of: ip.s_addr) { $0.map(String.init).joined(separator: ".") }
    }

    // A connected UDP socket selects the source address without sending a packet.
    static func suggestedHost(for peer: String, local: [String]) -> String {
        let fallback = local.first ?? ""
        guard addresses(peer) == [peer] else { return fallback }
        let fd = socket(AF_INET, SOCK_DGRAM, 0)
        guard fd >= 0 else { return fallback }
        defer { close(fd) }
        var endpoint = sockaddr_in()
        endpoint.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        endpoint.sin_family = sa_family_t(AF_INET)
        endpoint.sin_port = UInt16(8805).bigEndian
        endpoint.sin_addr.s_addr = inet_addr(peer)
        var size = socklen_t(endpoint.sin_len)
        let found = withUnsafeMutablePointer(to: &endpoint) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                connect(fd, $0, size) == 0 && getsockname(fd, $0, &size) == 0
            }
        }
        let host = dotted(endpoint.sin_addr)
        return found && local.contains(host) ? host : fallback
    }

    static func hex(_ value: String) -> Bool {
        value.utf8.count == 64 && value.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
    }

    func accepts(_ header: String?, now: Date) -> Bool {
        guard expires > now, let digest, let header, header.hasPrefix("Bearer ") else { return false }
        let token = String(header.dropFirst(7))
        return Self.hex(token) && SHA256.hash(data: Data(token.utf8)).map { String(format: "%02x", $0) }.joined() == digest
    }
}

@MainActor
final class MCPLAN: ObservableObject {
    static let shared = MCPLAN()
    struct Pending: Identifiable {
        let id = UUID()
        let peer: String
        let digest: String
        let code = String(format: "%06d", Int.random(in: 0...999999))
    }

    @Published private(set) var config = LANConfig()
    @Published private(set) var pending: Pending?
    @Published private(set) var available = [String]()
    @Published private(set) var deadline: Date?
    @Published var saveFailed = false
    private var listeners = [String: LANListener]()
    private var running = false
    private var dispatch: (@MainActor (Data, String, Bool) async -> LANResponse)?
    private let load: () -> LANConfig?
    private let persist: (LANConfig) -> Bool
    private static let store = SecureCodableStore<LANConfig>(name: "mcp-lan", legacyKey: nil, store: .shared, defaults: .standard, policy: .treatAsEmpty)

    init(load: (() -> LANConfig?)? = nil, persist: ((LANConfig) -> Bool)? = nil) {
        self.load = load ?? { Self.store.load() }
        self.persist = persist ?? { Self.store.save($0) }
    }

    func start(enabled: Bool, dispatch: @escaping @MainActor (Data, String, Bool) async -> LANResponse) {
        self.dispatch = dispatch
        config = load() ?? LANConfig()
        setRunning(enabled)
        Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(2))
                guard let self else { return }
                self.refresh()
            }
        }
    }

    func setRunning(_ enabled: Bool) {
        running = enabled
        if !enabled { cancel() }
        refresh()
    }

    func configure(_ next: LANConfig) {
        saveFailed = !persist(next)
        if saveFailed && !next.hosts.isEmpty && config.hosts.isEmpty { return }
        cancel()
        for listener in listeners.values { listener.stop() }
        listeners.removeAll()
        config = next
        refresh()
    }

    func updateHosts(_ hosts: [String]) {
        guard !config.hosts.isEmpty, deadline == nil,
              LANConfig.addresses(hosts.joined(separator: ",")) == hosts,
              !hosts.contains(config.peer) else { return }
        var next = config
        next.hosts = hosts
        saveFailed = !persist(next)
        guard !saveFailed else { return }
        config = next
        refresh()
    }

    private func refresh() {
        if let deadline, deadline <= Date() { cancel() }
        guard running, !config.hosts.isEmpty else {
            for listener in listeners.values { listener.stop() }
            listeners.removeAll()
            if !available.isEmpty { available = [] }
            return
        }
        let assigned = LANConfig.localAddresses()
        let hosts = config.hosts.filter { assigned.contains($0) }
        for (host, listener) in listeners where !hosts.contains(host) || listener.failed {
            listener.stop()
            listeners[host] = nil
        }
        for host in hosts where listeners[host] == nil {
            listeners[host] = try? LANListener(host: host, admit: { [weak self] peer in
                self?.admits(peer) == true
            }) { [weak self] request, peer in
                guard let self else { return LANResponse(403) }
                return await self.route(request, from: peer)
            }
        }
        let ready = hosts.filter { listeners[$0]?.ready == true }
        if ready != available { available = ready }
    }

    func open() {
        pending = nil
        deadline = Date().addingTimeInterval(120)
    }

    func cancel() {
        pending = nil
        deadline = nil
    }

    func approve(_ id: UUID, mail: Bool) -> Bool {
        guard let pending, pending.id == id, let deadline, deadline > Date() else { return false }
        var next = config
        next.peer = pending.peer
        next.digest = pending.digest
        next.expires = Date().addingTimeInterval(30 * 86400)
        next.mail = mail
        guard persist(next) else { saveFailed = true; return false }
        saveFailed = false
        config = next
        cancel()
        return true
    }

    func admits(_ peer: String) -> Bool {
        guard running, !config.hosts.isEmpty, LANConfig.addresses(peer) == [peer],
              !config.hosts.contains(peer) else { return false }
        if peer == config.peer, config.digest != nil, config.expires > Date() { return true }
        return (deadline ?? .distantPast) > Date() && (pending == nil || pending?.peer == peer)
    }

    func route(_ request: LANRequest, from peer: String) async -> LANResponse {
        guard admits(peer) else { return LANResponse(403) }
        if request.path == "/probe" {
            guard peer == config.peer, config.expires > Date(), let digest = config.digest,
                  LANConfig.hex(digest),
                  let data = try? JSONDecoder().decode([String:String].self, from: request.body),
                  let nonce = data["nonce"], LANConfig.hex(nonce) else { return LANResponse(403) }
            let bytes = stride(from: 0, to: 64, by: 2).compactMap {
                UInt8(digest.dropFirst($0).prefix(2), radix: 16)
            }
            let proof = HMAC<SHA256>.authenticationCode(for: Data(("owa-lan-v1:" + nonce).utf8),
                                                         using: SymmetricKey(data: Data(bytes)))
            return LANResponse(200, Data(proof.map { String(format: "%02x", $0) }.joined().utf8))
        }
        if request.path != "/mcp" { return pair(request, from: peer) }
        guard config.peer == peer, config.accepts(request.authorization, now: Date()), let dispatch else { return LANResponse(401) }
        let response = await dispatch(request.body, peer, config.mail)
        guard running, config.peer == peer, config.accepts(request.authorization, now: Date()) else { return LANResponse(403) }
        return response
    }

    func pair(_ request: LANRequest, from peer: String) -> LANResponse {
        guard let input = try? JSONDecoder().decode([String:String].self, from: request.body),
              let digest = input["digest"], LANConfig.hex(digest) else { return LANResponse(400) }
        if request.path == "/pair/status" {
            let approved = peer == config.peer && digest == config.digest && config.expires > Date()
            let waiting = peer == pending?.peer && pending?.digest == digest && (deadline ?? .distantPast) > Date()
            let state = approved ? "approved" : waiting ? "pending" : "denied"
            return LANResponse(200, Data("{\"state\":\"\(state)\"}".utf8))
        }
        guard request.path == "/pair", let deadline, deadline > Date(), pending == nil,
              LANConfig.addresses(peer) == [peer], !config.hosts.contains(peer),
              digest != config.digest else { return LANResponse(403) }
        let item = Pending(peer: peer, digest: digest)
        pending = item
        return LANResponse(200, Data("{\"code\":\"\(item.code)\"}".utf8))
    }
}
