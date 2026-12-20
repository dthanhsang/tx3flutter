import Foundation
import Combine
import Network
import Darwin

struct ScanResult: Identifiable, Hashable {
    let id = UUID()
    let host: String
    let port: UInt16
}

struct LocalNetworkInfo: Equatable {
    let ipAddress: String
    let subnetPrefix: String
    let interfaceName: String
}

enum NetworkConnectionMode: String, Equatable {
    case hotspot = "Đang phát Wi-Fi (Hotspot)"
    case wifi = "Đang bắt Wi-Fi"
    case cellularOnly = "Chỉ có 4G/5G"
    case offline = "Chưa có mạng"
}

struct NetworkEnvironment {
    let hotspot: LocalNetworkInfo?
    let wifi: LocalNetworkInfo?
    let hasCellular: Bool
}

@MainActor
final class NetworkScanner: ObservableObject {
    @Published private(set) var results: [ScanResult] = []
    @Published private(set) var isScanning = false
    @Published private(set) var progress = 0.0
    @Published private(set) var message = "Sẵn sàng quét mạng LAN"
    @Published private(set) var didFinishScan = false
    @Published private(set) var detectedLocalIP: String?
    @Published private(set) var connectionMode: NetworkConnectionMode = .offline
    @Published private(set) var hotspotInfo: LocalNetworkInfo?
    @Published private(set) var wifiInfo: LocalNetworkInfo?
    @Published var preferHotspotWhenBothActive = true
    @Published var subnetPrefix: String
    private var scanTask: Task<Void, Never>?

    init() {
        let env = Self.detectNetworkEnvironment()
        self.hotspotInfo = env.hotspot
        self.wifiInfo = env.wifi
        if let hs = env.hotspot {
            self.connectionMode = .hotspot
            self.detectedLocalIP = hs.ipAddress
            self.subnetPrefix = hs.subnetPrefix
        } else if let wf = env.wifi {
            self.connectionMode = .wifi
            self.detectedLocalIP = wf.ipAddress
            self.subnetPrefix = wf.subnetPrefix
        } else if env.hasCellular {
            self.connectionMode = .cellularOnly
            self.detectedLocalIP = nil
            self.subnetPrefix = "172.20.10"
        } else {
            self.connectionMode = .offline
            self.detectedLocalIP = nil
            self.subnetPrefix = "192.168.1"
        }
    }

    var hasBothHotspotAndWifi: Bool {
        hotspotInfo != nil && wifiInfo != nil
    }

    var defaultManualIPPrefix: String {
        let clean = Self.normalizePrefix(subnetPrefix)
        return Self.validPrefix(clean) ? "\(clean)." : "192.168.1."
    }

    func switchScanTarget(toHotspot: Bool) {
        preferHotspotWhenBothActive = toHotspot
        applyEnvironment(Self.detectNetworkEnvironment())
        message = toHotspot
            ? "Đã chuyển sang quét Hotspot (\(subnetPrefix).2–14)."
            : "Đã chuyển sang quét Wi-Fi (\(subnetPrefix).1–254)."
    }

    func refreshLocalNetwork() {
        let env = Self.detectNetworkEnvironment()
        applyEnvironment(env)
        switch connectionMode {
        case .hotspot:
            message = "Đang phát Wi-Fi (\(detectedLocalIP ?? "172.20.10.1")) — sẵn sàng quét nhanh 13 IP Box."
        case .wifi:
            message = "Đang bắt Wi-Fi (\(detectedLocalIP ?? subnetPrefix)) — sẵn sàng quét dải \(subnetPrefix).1–254."
        case .cellularOnly:
            message = "Bạn đang dùng 4G/5G (không quét được Box nội bộ). Hãy bật Điểm truy cập cá nhân (Hotspot) hoặc bắt Wi-Fi cùng Box."
        case .offline:
            message = "Chưa phát hiện Wi-Fi hoặc Hotspot."
        }
    }

    private func applyEnvironment(_ env: NetworkEnvironment) {
        hotspotInfo = env.hotspot
        wifiInfo = env.wifi
        if let hs = env.hotspot, (preferHotspotWhenBothActive || env.wifi == nil) {
            connectionMode = .hotspot
            detectedLocalIP = hs.ipAddress
            subnetPrefix = hs.subnetPrefix
        } else if let wf = env.wifi {
            connectionMode = .wifi
            detectedLocalIP = wf.ipAddress
            subnetPrefix = wf.subnetPrefix
        } else if env.hasCellular {
            connectionMode = .cellularOnly
            detectedLocalIP = nil
        } else {
            connectionMode = .offline
            detectedLocalIP = nil
        }
    }

    func scan(port: UInt16 = 5555) {
        stop()
        let env = Self.detectNetworkEnvironment()
        applyEnvironment(env)

        guard port > 0 else {
            message = "Cổng ADB phải từ 1 đến 65535."
            return
        }

        if connectionMode == .cellularOnly && hotspotInfo == nil && wifiInfo == nil {
            results = []
            progress = 0
            didFinishScan = true
            message = "Không thể quét Box qua IP mạng di động 4G/5G. Hãy bật Điểm truy cập cá nhân (Hotspot) cho Box bắt rồi bấm Quét lại."
            return
        }

        let cleanPrefix = Self.normalizePrefix(subnetPrefix)
        guard Self.validPrefix(cleanPrefix) else {
            message = "Dải mạng không hợp lệ. Ví dụ: 192.168.1 hoặc 172.20.10"
            return
        }
        subnetPrefix = cleanPrefix

        // Nếu đang phát Wi-Fi (Hotspot), iOS chỉ cấp IP trong dải .2 -> .14 (13 thiết bị) nên quét siêu nhanh!
        let hosts: [String]
        let rangeLabel: String
        if connectionMode == .hotspot && cleanPrefix == "172.20.10" {
            hosts = (2...14).map { "\(cleanPrefix).\($0)" }
            rangeLabel = "\(cleanPrefix).2–14 (Hotspot)"
        } else {
            hosts = (1...254).map { "\(cleanPrefix).\($0)" }
            rangeLabel = "\(cleanPrefix).1–254"
        }

        results = []
        progress = 0
        didFinishScan = false
        isScanning = true
        message = "Đang kiểm tra \(rangeLabel), cổng \(port)…"

        scanTask = Task {
            var completed = 0
            await withTaskGroup(of: String?.self) { group in
                var index = 0
                let concurrency = min(32, hosts.count)
                func enqueue() {
                    guard index < hosts.count else { return }
                    let host = hosts[index]
                    index += 1
                    group.addTask { await Self.probe(host: host, port: port) ? host : nil }
                }
                for _ in 0..<concurrency { enqueue() }
                while let found = await group.next() {
                    if Task.isCancelled { break }
                    completed += 1
                    progress = Double(completed) / Double(hosts.count)
                    if let found, !results.contains(where: { $0.host == found }) {
                        results.append(ScanResult(host: found, port: port))
                        results.sort { Self.ipNumber($0.host) < Self.ipNumber($1.host) }
                    }
                    enqueue()
                }
            }
            if !Task.isCancelled {
                isScanning = false
                didFinishScan = true
                progress = 1
                if results.isEmpty {
                    message = connectionMode == .hotspot
                        ? "Chưa thấy Box nào mở cổng \(port) trên Hotspot \(rangeLabel). Hãy chắc chắn Box đã bật ADB qua mạng và kết nối vào Hotspot của iPhone."
                        : "Không tìm thấy thiết bị mở cổng \(port) trong dải \(cleanPrefix).x. Bạn có thể nhập IP thủ công bên dưới."
                } else {
                    message = "Tìm thấy \(results.count) địa chỉ mở cổng TCP \(port) (\(rangeLabel)). Hãy kết nối để xác minh ADB."
                }
            }
        }
    }

    func stop() {
        scanTask?.cancel()
        scanTask = nil
        if isScanning {
            isScanning = false
            message = "Đã dừng quét."
        }
    }

    nonisolated private static func probe(host: String, port: UInt16) async -> Bool {
        guard port > 0, let nwPort = NWEndpoint.Port(rawValue: port) else { return false }
        return await withCheckedContinuation { continuation in
            let connection = NWConnection(host: NWEndpoint.Host(host), port: nwPort, using: .tcp)
            let queue = DispatchQueue(label: "adbbox.probe.\(host).\(port)")
            let lock = NSLock()
            var finished = false
            func finish(_ value: Bool) {
                lock.lock()
                let shouldFinish = !finished
                finished = true
                lock.unlock()
                guard shouldFinish else { return }
                connection.cancel()
                continuation.resume(returning: value)
            }
            connection.stateUpdateHandler = { state in
                switch state {
                case .ready: finish(true)
                case .failed, .cancelled: finish(false)
                default: break
                }
            }
            connection.start(queue: queue)
            queue.asyncAfter(deadline: .now() + 0.9) { finish(false) }
        }
    }

    static func detectNetworkEnvironment() -> NetworkEnvironment {
        var interfaces: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&interfaces) == 0, let first = interfaces else {
            return NetworkEnvironment(hotspot: nil, wifi: nil, hasCellular: false)
        }
        defer { freeifaddrs(interfaces) }

        var hotspot: LocalNetworkInfo?
        var wifi: LocalNetworkInfo?
        var hasCellular = false

        for pointer in sequence(first: first, next: { $0.pointee.ifa_next }) {
            let interface = pointer.pointee
            guard let address = interface.ifa_addr, address.pointee.sa_family == UInt8(AF_INET) else { continue }
            let name = String(cString: interface.ifa_name)
            let flags = Int32(interface.ifa_flags)
            guard (flags & IFF_UP) != 0, (flags & IFF_LOOPBACK) == 0 else { continue }

            if name.hasPrefix("pdp_ip") {
                hasCellular = true
                continue
            }

            let ipv4 = address.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { $0.pointee.sin_addr }
            var addr = ipv4
            var buffer = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
            let ip = buffer.withUnsafeMutableBufferPointer { output in
                withUnsafePointer(to: &addr) { pointer in
                    inet_ntop(AF_INET, pointer, output.baseAddress, socklen_t(INET_ADDRSTRLEN))
                }
            }.map { String(cString: $0) } ?? ""

            guard !ip.isEmpty, !ip.hasPrefix("127."), !ip.hasPrefix("169.254.") else { continue }
            let parts = ip.split(separator: ".")
            guard parts.count == 4 else { continue }
            let info = LocalNetworkInfo(
                ipAddress: ip,
                subnetPrefix: parts.prefix(3).joined(separator: "."),
                interfaceName: name
            )

            if name.hasPrefix("bridge") {
                if hotspot == nil || name == "bridge100" {
                    hotspot = info
                }
            } else if name == "en0" {
                wifi = info
            }
        }
        return NetworkEnvironment(hotspot: hotspot, wifi: wifi, hasCellular: hasCellular)
    }

    static func detectLocalNetwork() -> LocalNetworkInfo? {
        let env = detectNetworkEnvironment()
        return env.hotspot ?? env.wifi
    }

    static func detectLocalSubnet() -> String? {
        detectLocalNetwork()?.subnetPrefix
    }

    static func normalizePrefix(_ value: String) -> String {
        var clean = value.trimmingCharacters(in: .whitespacesAndNewlines)
        while clean.hasSuffix(".") { clean.removeLast() }
        return clean
    }

    nonisolated static func validPrefix(_ value: String) -> Bool {
        let parts = value.split(separator: ".")
        return parts.count == 3 && parts.allSatisfy { part in
            guard let n = Int(part) else { return false }
            return (0...255).contains(n)
        }
    }

    nonisolated static func isValidIPv4(_ value: String) -> Bool {
        let parts = value.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: ".", omittingEmptySubsequences: false)
        return parts.count == 4 && parts.allSatisfy { part in
            guard !part.isEmpty, let n = Int(part) else { return false }
            return (0...255).contains(n)
        }
    }

    nonisolated private static func ipNumber(_ host: String) -> Int {
        host.split(separator: ".").reduce(0) { ($0 << 8) + (Int($1) ?? 0) }
    }
}
