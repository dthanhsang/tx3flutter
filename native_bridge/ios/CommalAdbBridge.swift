import Foundation
import Flutter
import Network

/// Cầu nối MethodChannel('com.dts.commal_tools/adb') kết nối đầy đủ Flutter với
/// ADBKeyStore.swift, DirectADBClient.swift, NetworkScanner.swift và AirDroidAutomator.swift.
final class CommalAdbBridge {
    static let shared = CommalAdbBridge()
    private let keyStore = ADBKeyStore()
    private var client: DirectADBClient?

    func attach(messenger: FlutterBinaryMessenger) {
        let channel = FlutterMethodChannel(name: "com.dts.commal_tools/adb", binaryMessenger: messenger)
        channel.setMethodCallHandler { [weak self] call, result in
            guard let self = self else { return }
            let args = call.arguments as? [String: Any] ?? [:]
            switch call.method {
            case "connect":
                let host = (args["host"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                let port = UInt16(args["port"] as? Int ?? 5555)
                guard !host.isEmpty else {
                    result(FlutterError(code: "ADB_CONNECT", message: "Thiếu địa chỉ IP", details: nil))
                    return
                }
                Task {
                    do {
                        self.client?.close()
                        let kp = try self.keyStore.loadOrCreate()
                        let newClient = DirectADBClient(host: host, port: port, privateKey: kp.privateKey, publicKey: kp.publicKey)
                        try await newClient.connect(timeout: 25)
                        self.client = newClient
                        DispatchQueue.main.async { result("Connected \(host):\(port)") }
                    } catch {
                        DispatchQueue.main.async {
                            result(FlutterError(code: "ADB_CONNECT", message: error.localizedDescription, details: nil))
                        }
                    }
                }

            case "disconnect":
                self.client?.close()
                self.client = nil
                result(true)

            case "shell":
                let cmd = args["command"] as? String ?? ""
                guard let client = self.client else {
                    result(FlutterError(code: "ADB_SHELL", message: "Chưa kết nối ADB", details: nil))
                    return
                }
                Task {
                    do {
                        let out = try await client.executeShell(cmd, timeout: 20)
                        DispatchQueue.main.async { result(out) }
                    } catch {
                        DispatchQueue.main.async {
                            result(FlutterError(code: "ADB_SHELL", message: error.localizedDescription, details: nil))
                        }
                    }
                }

            case "installApk":
                let path = args["path"] as? String ?? ""
                let url = URL(fileURLWithPath: path)
                let fileName = url.lastPathComponent
                guard let client = self.client else {
                    result("✗ Chưa kết nối ADB")
                    return
                }
                Task {
                    let remotePath = "/data/local/tmp/dts_install.apk"
                    do {
                        let data = try Data(contentsOf: url)
                        try await client.pushFile(data: data, remotePath: remotePath)
                        let out = try await client.executeShell("pm install -r -d \(remotePath)", timeout: 120)
                        _ = try? await client.executeShell("rm -f \(remotePath)", timeout: 10)
                        let trimmed = out.trimmingCharacters(in: .whitespacesAndNewlines)
                        let ok = trimmed.localizedCaseInsensitiveContains("Success")
                        DispatchQueue.main.async {
                            result(ok ? "✓ Cài thành công: \(fileName)" : "✗ Thất bại (\(fileName)): \(trimmed.isEmpty ? "Không có phản hồi" : trimmed)")
                        }
                    } catch {
                        _ = try? await client.executeShell("rm -f \(remotePath)", timeout: 8)
                        DispatchQueue.main.async {
                            result("✗ \(fileName): \(error.localizedDescription)")
                        }
                    }
                }

            case "scanLan":
                let port = UInt16(args["port"] as? Int ?? 5555)
                Task {
                    let found = await self.scanSubnetHosts(port: port)
                    DispatchQueue.main.async { result(found) }
                }

            case "runAirDroid":
                let email = args["email"] as? String ?? ""
                let password = args["password"] as? String ?? ""
                guard let client = self.client else {
                    result(FlutterError(code: "AIRDROID_ERR", message: "Chưa kết nối ADB", details: nil))
                    return
                }
                Task {
                    var lastMessage = "Hoàn tất cấu hình AirDroid"
                    let automator = await MainActor.run { AirDroidAutomator() }
                    await automator.startLogin(
                        email: email,
                        password: password,
                        using: { cmd in
                            try await client.executeShell(cmd, timeout: 25)
                        },
                        onComplete: { err in
                            if let err = err, !err.isEmpty {
                                lastMessage = "AirDroid: \(err)"
                            } else {
                                lastMessage = "AirDroid: Đã hoàn tất thiết lập"
                            }
                        }
                    )
                    DispatchQueue.main.async { result(lastMessage) }
                }

            default:
                result(FlutterMethodNotImplemented)
            }
        }
    }

    private func scanSubnetHosts(port: UInt16) async -> [String] {
        let info: (prefix: String?, localIp: String?) = await MainActor.run {
            (NetworkScanner.detectLocalSubnet(), NetworkScanner.detectLocalNetwork()?.ipAddress)
        }
        guard let prefix = info.prefix else { return [] }
        let localIp = info.localIp
        let range = (prefix == "172.20.10") ? Array(2...14) : Array(1...254)
        let targets = range.map { "\(prefix).\($0)" }.filter { $0 != localIp }

        return await withTaskGroup(of: String?.self) { group in
            for host in targets {
                group.addTask {
                    let open = await self.isPortOpen(host: host, port: port, timeoutSeconds: 0.45)
                    return open ? host : nil
                }
            }
            var hits: [String] = []
            for await item in group {
                if let ip = item { hits.append(ip) }
            }
            return hits.sorted {
                let a = Int($0.split(separator: ".").last ?? "0") ?? 0
                let b = Int($1.split(separator: ".").last ?? "0") ?? 0
                return a < b
            }
        }
    }

    private func isPortOpen(host: String, port: UInt16, timeoutSeconds: TimeInterval) async -> Bool {
        guard let nwPort = NWEndpoint.Port(rawValue: port) else { return false }
        return await withCheckedContinuation { continuation in
            let connection = NWConnection(host: NWEndpoint.Host(host), port: nwPort, using: .tcp)
            let lock = NSLock()
            var finished = false
            let finish: (Bool) -> Void = { ok in
                lock.lock()
                defer { lock.unlock() }
                guard !finished else { return }
                finished = true
                connection.cancel()
                continuation.resume(returning: ok)
            }
            connection.stateUpdateHandler = { state in
                switch state {
                case .ready: finish(true)
                case .failed, .cancelled: finish(false)
                default: break
                }
            }
            connection.start(queue: .global(qos: .utility))
            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + timeoutSeconds) {
                finish(false)
            }
        }
    }
}
