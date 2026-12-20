import Foundation
import Combine
import Security

struct BoxHealthInfo {
    var model: String = "—"
    var androidVersion: String = "—"
    var cpuTemp: String = "—"
    var ramSummary: String = "—"
    var storageSummary: String = "—"
    var uptime: String = "—"
    var checkedAt: Date = .now
}

struct LauncherOption: Identifiable, Equatable {
    var id: String { component }
    let component: String
    let packageName: String
}

struct CleanTVItem: Identifiable, Equatable {
    var id: String { packageName }
    let packageName: String
    let reason: String
    var isSelected: Bool = true
}

@MainActor
final class ADBService: ObservableObject {
    @Published private(set) var connectedBox: AndroidBox?
    @Published private(set) var isConnecting = false
    @Published private(set) var isExecuting = false
    @Published private(set) var liveBoxOutput: String = ""
    @Published var statusText = "Chưa kết nối"
    @Published var lastError: String?
    @Published var commandHistory: [CommandEntry] = []
    @Published private(set) var logs: [ADBLogEntry] = []

    private let keyStore = ADBKeyStore()
    private var client: DirectADBClient?

    static let muteYouTubeCommand = "pm disable --user 0 com.kingroot.kinguser/com.kingroot.common.utils.system.monitor.top.TopAppMonitorAccessibilityService && settings delete secure enabled_accessibility_services && settings put secure accessibility_enabled 0"

    func log(_ level: ADBLogLevel, _ message: String, command: String? = nil) {
        logs.insert(ADBLogEntry(level: level, message: message, command: command), at: 0)
        if logs.count > 250 {
            logs.removeSubrange(250...)
        }
    }

    func clearLogs() {
        logs.removeAll()
        liveBoxOutput = ""
        log(.info, "Đã xóa nhật ký.")
    }

    func exportLogsText() -> String {
        logs.reversed().map(\.formattedLine).joined(separator: "\n")
    }

    private func makeClient(host: String, port: UInt16, timeout: TimeInterval = 45) async throws -> DirectADBClient {
        let keyPair = try keyStore.loadOrCreate()
        let direct = DirectADBClient(
            host: host,
            port: port,
            privateKey: keyPair.privateKey,
            publicKey: keyPair.publicKey
        )
        try await direct.connect(timeout: timeout)
        return direct
    }

    @discardableResult
    func connect(to box: AndroidBox) async -> Bool {
        guard !isConnecting else {
            log(.warning, "Đang có tiến trình kết nối khác tới \(box.address).")
            return false
        }
        let cleanHost = box.host.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanHost.isEmpty, box.port > 0 else {
            let msg = "Địa chỉ IP hoặc cổng không hợp lệ (\(cleanHost):\(box.port))."
            lastError = msg
            statusText = "IP/Port lỗi"
            log(.error, msg)
            return false
        }

        let targetAddress = "\(cleanHost):\(box.port)"

        if let current = connectedBox, current.address == targetAddress, let client, client.isConnected {
            log(.command, "adb connect \(targetAddress)", command: "adb connect \(targetAddress)")
            log(.output, "already connected to \(targetAddress)")
            liveBoxOutput = "C:\\> adb connect \(targetAddress)\nalready connected to \(targetAddress)"
            statusText = "Đã kết nối · \(current.nickname)"
            return true
        }

        await disconnect(silent: true)
        isConnecting = true
        lastError = nil
        statusText = "Đang kết nối…"
        log(.command, "adb connect \(targetAddress)", command: "adb connect \(targetAddress)")
        defer { isConnecting = false }

        do {
            let direct = try await makeClient(host: cleanHost, port: box.port, timeout: 45)
            client = direct
            connectedBox = box
            statusText = "Đã kết nối · \(box.nickname)"
            let msg = "connected to \(targetAddress)"
            liveBoxOutput = "C:\\> adb connect \(targetAddress)\n\(msg)"
            log(.output, msg)
            return true
        } catch {
            client = nil
            connectedBox = nil
            statusText = "Kết nối thất bại"
            let message = Self.friendlyMessage(error, address: targetAddress)
            lastError = message
            liveBoxOutput = "C:\\> adb connect \(targetAddress)\n\(message)"
            log(.error, message)
            return false
        }
    }

    func disconnect(silent: Bool = false) async {
        let prevAddress = connectedBox?.address
        if let client {
            client.close()
            if !silent {
                log(.command, "adb disconnect", command: "adb disconnect")
                let msg = prevAddress.map { "disconnected \($0)" } ?? "disconnected everything"
                log(.output, msg)
                liveBoxOutput = "C:\\> adb disconnect\n\(msg)"
            }
        }
        client = nil
        connectedBox = nil
        if !silent {
            statusText = "Chưa kết nối"
        }
    }

    /// Phím tắt Tắt tiếng YouTube đọc (bỏ qua B1 nếu đã kết nối, chạy nguyên 1 dòng lệnh giống hệt Windows CMD)
    @discardableResult
    func runMuteYouTubeReading(targetBox: AndroidBox?) async -> Bool {
        if connectedBox == nil {
            guard let box = targetBox else {
                let msg = "error: no devices/emulators found — hãy nhập IP hợp lệ trước."
                lastError = msg
                log(.error, msg)
                return false
            }
            let connected = await connect(to: box)
            guard connected else { return false }
        } else if let current = connectedBox {
            log(.output, "already connected to \(current.address)")
        }

        return (await runRawShell(Self.muteYouTubeCommand, recordHistory: true))?.succeeded ?? false
    }

    @Published private(set) var isBatchRunning = false
    @Published private(set) var batchProgressText = ""
    @Published private(set) var healthInfo: BoxHealthInfo?
    @Published private(set) var isCheckingHealth = false
    @Published private(set) var isInstallingAPK = false
    @Published private(set) var apkProgressText = ""
    @Published private(set) var installedApps: [String] = []
    @Published private(set) var systemApps: [String] = []
    @Published private(set) var isLoadingApps = false
    @Published private(set) var launcherOptions: [LauncherOption] = []
    @Published private(set) var currentLauncher: String = ""
    @Published private(set) var isLoadingLaunchers = false
    @Published private(set) var isSyncingTime = false
    @Published var cleanTVItems: [CleanTVItem] = []
    @Published private(set) var isScanningCleanTV = false
    @Published private(set) var isRunningCleanTV = false
    @Published private(set) var lastDisabledCleanTVPackages: [String] = UserDefaults.standard.stringArray(forKey: "adbbox.cleantv.disabled.v1") ?? []
    @Published private(set) var isInstallingTVOSLauncher = false
    @Published private(set) var tvOSLauncherProgressText = ""
    @Published private(set) var tvOSLauncherLatestVersion = ""

    static let defaultLauncherPackages = [
        "com.android.launcher",
        "com.oranth.tvlauncher",
        "com.oranth.launcher"
    ]

    /// Cố gắng lấy địa chỉ MAC mặc định (ưu tiên eth0 -> ro.boot.mac -> wlan0 -> ip link)
    func fetchMACAddress() async -> String? {
        guard let box = connectedBox else { return nil }
        let probe = "echo ETH=$(cat /sys/class/net/eth0/address 2>/dev/null); echo BOOT=$(getprop ro.boot.mac 2>/dev/null); echo WLAN=$(cat /sys/class/net/wlan0/address 2>/dev/null); echo IPLINK=$(ip link show eth0 2>/dev/null; ip link show wlan0 2>/dev/null)"
        do {
            let activeClient: DirectADBClient
            if let existing = client, existing.isConnected {
                activeClient = existing
            } else {
                let fresh = try await makeClient(host: box.host, port: box.port, timeout: 10)
                client = fresh
                activeClient = fresh
            }
            let output = try await activeClient.executeShell(probe, timeout: 8)
            if let mac = Self.extractBestMAC(from: output) {
                log(.info, "MAC của \(box.host): \(mac)")
                return mac
            }
            return nil
        } catch {
            return nil
        }
    }

    func sendKeyEvent(_ code: Int, label: String) async {
        guard connectedBox != nil else { return }
        log(.command, "adb shell input keyevent \(code)", command: "adb shell input keyevent \(code)")
        do {
            if let activeClient = client, activeClient.isConnected {
                _ = try await activeClient.executeShell("input keyevent \(code)", timeout: 5)
            } else if let box = connectedBox {
                let fresh = try await makeClient(host: box.host, port: box.port, timeout: 8)
                client = fresh
                _ = try await fresh.executeShell("input keyevent \(code)", timeout: 5)
            }
            log(.output, "Đã gửi phím: \(label) (keyevent \(code))")
        } catch {
            log(.error, "Lỗi gửi phím \(label): \(error.localizedDescription)")
        }
    }

    // MARK: - Công cụ kỹ thuật: Sức khoẻ Box, Cài APK, Quản lý App

    func fetchHealthReport() async -> BoxHealthInfo? {
        guard let box = connectedBox else { return nil }
        isCheckingHealth = true
        defer { isCheckingHealth = false }

        let probe = """
        echo MODEL=$(getprop ro.product.model 2>/dev/null);
        echo AND=$(getprop ro.build.version.release 2>/dev/null);
        echo TEMP=$(cat /sys/class/thermal/thermal_zone0/temp 2>/dev/null || echo "");
        echo MEM=$(grep -E "MemTotal|MemAvailable|MemFree" /proc/meminfo 2>/dev/null | tr '\\n' ';');
        echo DISK=$(df -h /data 2>/dev/null | tail -n 1);
        echo UP=$(uptime 2>/dev/null | sed 's/.*up //; s/,.*//')
        """
        do {
            let activeClient: DirectADBClient
            if let existing = client, existing.isConnected {
                activeClient = existing
            } else {
                let fresh = try await makeClient(host: box.host, port: box.port, timeout: 10)
                client = fresh
                activeClient = fresh
            }
            let out = try await activeClient.executeShell(probe.replacingOccurrences(of: "\n", with: " "), timeout: 10)
            var info = BoxHealthInfo()
            for line in out.components(separatedBy: .newlines) {
                let t = line.trimmingCharacters(in: .whitespacesAndNewlines)
                if t.hasPrefix("MODEL=") {
                    let v = String(t.dropFirst(6)).trimmingCharacters(in: .whitespaces)
                    if !v.isEmpty { info.model = v }
                } else if t.hasPrefix("AND=") {
                    let v = String(t.dropFirst(4)).trimmingCharacters(in: .whitespaces)
                    if !v.isEmpty { info.androidVersion = "Android \(v)" }
                } else if t.hasPrefix("TEMP=") {
                    let raw = String(t.dropFirst(5)).trimmingCharacters(in: .whitespaces)
                    if let num = Double(raw), num > 0 {
                        let celsius = num > 1000 ? num / 1000.0 : num
                        info.cpuTemp = String(format: "%.1f °C", celsius)
                    }
                } else if t.hasPrefix("MEM=") {
                    let memRaw = String(t.dropFirst(4))
                    var totalKB = 0.0
                    var availKB = 0.0
                    for part in memRaw.split(separator: ";") {
                        let digits = part.filter { $0.isNumber }
                        if part.contains("MemTotal"), let v = Double(digits) { totalKB = v }
                        if part.contains("MemAvailable"), let v = Double(digits) { availKB = v }
                        if availKB == 0, part.contains("MemFree"), let v = Double(digits) { availKB = v }
                    }
                    if totalKB > 0 {
                        let totalMB = Int(totalKB / 1024)
                        let freeMB = Int(availKB / 1024)
                        let usedMB = max(0, totalMB - freeMB)
                        info.ramSummary = "\(usedMB)/\(totalMB) MB (trống \(freeMB) MB)"
                    }
                } else if t.hasPrefix("DISK=") {
                    let cols = String(t.dropFirst(5)).split(whereSeparator: { $0.isWhitespace }).map(String.init)
                    if cols.count >= 4 {
                        info.storageSummary = "Trống \(cols[3]) / \(cols[1])"
                    }
                } else if t.hasPrefix("UP=") {
                    let v = String(t.dropFirst(3)).trimmingCharacters(in: .whitespaces)
                    if !v.isEmpty { info.uptime = v }
                }
            }
            healthInfo = info
            log(.info, "Đã kiểm tra sức khoẻ Box: \(info.model) · \(info.androidVersion) · \(info.cpuTemp)")
            return info
        } catch {
            log(.error, "Lỗi kiểm tra sức khoẻ Box: \(error.localizedDescription)")
            return nil
        }
    }

    func installAPK(data: Data, fileName: String) async -> (Bool, String) {
        guard let box = connectedBox else {
            return (false, "Hãy kết nối ADB trước khi cài APK.")
        }
        isInstallingAPK = true
        apkProgressText = "Đang đẩy \(fileName) (\(data.count / 1024) KB)…"
        defer {
            isInstallingAPK = false
            apkProgressText = ""
        }

        let remotePath = "/data/local/tmp/adbbox_install.apk"
        do {
            let activeClient: DirectADBClient
            if let existing = client, existing.isConnected {
                activeClient = existing
            } else {
                let fresh = try await makeClient(host: box.host, port: box.port, timeout: 15)
                client = fresh
                activeClient = fresh
            }
            log(.info, "Đẩy APK lên Box: \(fileName) (\(data.count / 1024) KB)")
            try await activeClient.pushFile(data: data, remotePath: remotePath)
            apkProgressText = "Đang cài đặt trên Box…"
            log(.command, "adb shell pm install -r -d \(remotePath)", command: "pm install -r -d \(remotePath)")
            let out = try await activeClient.executeShell("pm install -r -d \(remotePath)", timeout: 90)
            _ = try? await activeClient.executeShell("rm -f \(remotePath)", timeout: 5)
            let trimmed = out.trimmingCharacters(in: .whitespacesAndNewlines)
            let ok = trimmed.localizedCaseInsensitiveContains("Success")
            if ok {
                log(.output, "Cài APK thành công: \(fileName)")
                return (true, "Đã cài đặt thành công \(fileName)!")
            } else {
                log(.error, "Cài APK thất bại: \(trimmed)")
                return (false, trimmed.isEmpty ? "Cài đặt thất bại." : trimmed)
            }
        } catch {
            log(.error, "Lỗi cài APK: \(error.localizedDescription)")
            return (false, error.localizedDescription)
        }
    }

    @discardableResult
    func fetchInstalledApps() async -> (Bool, String) {
        guard let box = connectedBox else {
            return (false, "Hãy kết nối ADB trước khi tải danh sách ứng dụng.")
        }
        isLoadingApps = true
        defer { isLoadingApps = false }

        do {
            let activeClient: DirectADBClient
            if let existing = client, existing.isConnected {
                activeClient = existing
            } else {
                let fresh = try await makeClient(host: box.host, port: box.port, timeout: 10)
                client = fresh
                activeClient = fresh
            }
            let userOut = try await activeClient.executeShell("pm list packages -3", timeout: 12)
            let sysOut = try await activeClient.executeShell("pm list packages -s", timeout: 15)

            func parsePackages(_ raw: String) -> [String] {
                raw.components(separatedBy: .newlines)
                    .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .filter { $0.hasPrefix("package:") }
                    .map { String($0.dropFirst(8)).trimmingCharacters(in: .whitespaces) }
                    .filter { !$0.isEmpty }
                    .sorted()
            }

            let userList = parsePackages(userOut)
            let sysList = parsePackages(sysOut)
            installedApps = userList
            systemApps = sysList
            let msg = "Đã tải \(userList.count) ứng dụng cài đặt & \(sysList.count) ứng dụng hệ thống."
            log(.info, msg)
            return (true, msg)
        } catch {
            let msg = "Lỗi tải danh sách ứng dụng: \(error.localizedDescription)"
            log(.error, msg)
            return (false, msg)
        }
    }

    func openApp(_ pkg: String) async -> (Bool, String) {
        guard let res = await runRawShell("monkey -p \(pkg) -c android.intent.category.LAUNCHER 1", recordHistory: false) else {
            return (false, "Không thể mở \(pkg). Hãy kiểm tra kết nối ADB.")
        }
        let out = res.output.trimmingCharacters(in: .whitespacesAndNewlines)
        if out.localizedCaseInsensitiveContains("No activities found") || out.localizedCaseInsensitiveContains("Error") {
            return (false, "Không tìm thấy màn hình khởi chạy cho \(pkg).")
        }
        return (res.succeeded, res.succeeded ? "Đã gửi lệnh mở ứng dụng \(pkg)." : (out.isEmpty ? "Mở ứng dụng thất bại." : out))
    }

    func forceStopApp(_ pkg: String) async -> (Bool, String) {
        guard let res = await runRawShell("am force-stop \(pkg)", recordHistory: false) else {
            return (false, "Không thể ép dừng \(pkg). Hãy kiểm tra kết nối ADB.")
        }
        let out = res.output.trimmingCharacters(in: .whitespacesAndNewlines)
        return (res.succeeded, res.succeeded ? "Đã ép dừng ứng dụng \(pkg)." : (out.isEmpty ? "Ép dừng thất bại." : out))
    }

    func clearAppData(_ pkg: String) async -> (Bool, String) {
        guard let res = await runRawShell("pm clear \(pkg)", recordHistory: false) else {
            return (false, "Không thể xoá dữ liệu \(pkg). Hãy kiểm tra kết nối ADB.")
        }
        let out = res.output.trimmingCharacters(in: .whitespacesAndNewlines)
        let ok = res.succeeded && out.localizedCaseInsensitiveContains("Success")
        if ok {
            return (true, "Đã xoá toàn bộ dữ liệu của \(pkg).")
        }
        return (false, out.isEmpty ? "Xoá dữ liệu \(pkg) thất bại." : "Xoá dữ liệu \(pkg) thất bại: \(out)")
    }

    func uninstallApp(_ pkg: String) async -> (Bool, String) {
        guard let res = await runRawShell("pm uninstall \(pkg)", recordHistory: false) else {
            return (false, "Không thể gỡ \(pkg). Hãy kiểm tra kết nối ADB.")
        }
        let out = res.output.trimmingCharacters(in: .whitespacesAndNewlines)
        let ok = res.succeeded && out.localizedCaseInsensitiveContains("Success")
        if ok {
            installedApps.removeAll { $0 == pkg }
            systemApps.removeAll { $0 == pkg }
            return (true, "Đã gỡ cài đặt ứng dụng \(pkg).")
        }
        return (false, out.isEmpty ? "Gỡ \(pkg) thất bại." : "Gỡ \(pkg) thất bại: \(out)")
    }

    func syncTimeFromDevice() async -> (Bool, String) {
        guard let box = connectedBox else {
            return (false, "Hãy kết nối ADB trước khi đồng bộ thời gian.")
        }
        isSyncingTime = true
        defer { isSyncingTime = false }

        let now = Date()
        let tzId = TimeZone.current.identifier
        let fmt = DateFormatter()
        fmt.locale = Locale(identifier: "en_US_POSIX")
        fmt.timeZone = TimeZone.current
        fmt.dateFormat = "MMddHHmmyyyy.ss"
        let androidDate = fmt.string(from: now)

        let displayFmt = DateFormatter()
        displayFmt.dateFormat = "HH:mm:ss dd/MM/yyyy"
        let displayTime = displayFmt.string(from: now)

        do {
            let activeClient: DirectADBClient
            if let existing = client, existing.isConnected {
                activeClient = existing
            } else {
                let fresh = try await makeClient(host: box.host, port: box.port, timeout: 10)
                client = fresh
                activeClient = fresh
            }
            let cmd = "settings put global auto_time 0; settings put global auto_time_zone 0; setprop persist.sys.timezone \(tzId); date \(androidDate) 2>/dev/null || date -s \"\(displayTime)\" 2>/dev/null; am broadcast -a android.intent.action.TIME_SET 2>/dev/null || true; date"
            log(.command, "Đồng bộ giờ: \(displayTime) (\(tzId))", command: cmd)
            let out = try await activeClient.executeShell(cmd, timeout: 12)
            let lastLine = out.components(separatedBy: .newlines)
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .last(where: { !$0.isEmpty }) ?? displayTime
            let msg = "Đã đồng bộ múi giờ \(tzId) và thời gian.\nGiờ trên Box: \(lastLine)"
            log(.output, msg)
            return (true, msg)
        } catch {
            let msg = "Đồng bộ thời gian thất bại: \(error.localizedDescription)"
            log(.error, msg)
            return (false, msg)
        }
    }

    func installMultipleAPKs(items: [(name: String, data: Data)]) async -> (okCount: Int, failCount: Int, summary: String) {
        guard !items.isEmpty else {
            return (0, 0, "Chưa chọn file APK nào.")
        }
        guard let box = connectedBox else {
            return (0, items.count, "Hãy kết nối ADB trước khi cài APK.")
        }
        isInstallingAPK = true
        defer {
            isInstallingAPK = false
            apkProgressText = ""
        }

        var okCount = 0
        var failCount = 0
        var lines: [String] = []

        do {
            let activeClient: DirectADBClient
            if let existing = client, existing.isConnected {
                activeClient = existing
            } else {
                let fresh = try await makeClient(host: box.host, port: box.port, timeout: 15)
                client = fresh
                activeClient = fresh
            }

            for (idx, item) in items.enumerated() {
                let remotePath = "/data/local/tmp/adbbox_install_\(idx).apk"
                apkProgressText = "Đang đẩy (\(idx + 1)/\(items.count)): \(item.name)…"
                log(.info, "Đẩy APK (\(idx + 1)/\(items.count)): \(item.name) (\(item.data.count / 1024) KB)")
                do {
                    try await activeClient.pushFile(data: item.data, remotePath: remotePath)
                    apkProgressText = "Đang cài (\(idx + 1)/\(items.count)): \(item.name)…"
                    let out = try await activeClient.executeShell("pm install -r -d \(remotePath)", timeout: 90)
                    _ = try? await activeClient.executeShell("rm -f \(remotePath)", timeout: 5)
                    let trimmed = out.trimmingCharacters(in: .whitespacesAndNewlines)
                    if trimmed.localizedCaseInsensitiveContains("Success") {
                        okCount += 1
                        lines.append("✓ \(item.name)")
                        log(.output, "Cài APK thành công: \(item.name)")
                    } else {
                        failCount += 1
                        lines.append("✗ \(item.name): \(trimmed.isEmpty ? "Thất bại" : trimmed)")
                        log(.error, "Cài APK thất bại (\(item.name)): \(trimmed)")
                    }
                } catch {
                    failCount += 1
                    lines.append("✗ \(item.name): \(error.localizedDescription)")
                    log(.error, "Lỗi cài APK (\(item.name)): \(error.localizedDescription)")
                }
            }
        } catch {
            return (0, items.count, "Không kết nối được Box: \(error.localizedDescription)")
        }

        let header = "Thành công \(okCount)/\(items.count) APK" + (failCount > 0 ? " (thất bại \(failCount))" : "")
        let summary = ([header] + lines).joined(separator: "\n")
        return (okCount, failCount, summary)
    }

    @discardableResult
    func fetchLaunchers() async -> (Bool, String) {
        guard let box = connectedBox else {
            return (false, "Hãy kết nối ADB trước khi quét Launcher.")
        }
        isLoadingLaunchers = true
        defer { isLoadingLaunchers = false }

        do {
            let activeClient: DirectADBClient
            if let existing = client, existing.isConnected {
                activeClient = existing
            } else {
                let fresh = try await makeClient(host: box.host, port: box.port, timeout: 10)
                client = fresh
                activeClient = fresh
            }

            // 1. Lấy launcher hiện tại (hỗ trợ cả Android 7.1 cũ lẫn Android 8+)
            let curOut = (try? await activeClient.executeShell(
                "cmd package resolve-activity --brief -a android.intent.action.MAIN -c android.intent.category.HOME 2>/dev/null || dumpsys activity activities 2>/dev/null | grep -m1 mResumedActivity",
                timeout: 8
            )) ?? ""
            let curComp = curOut.components(separatedBy: .newlines)
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .last(where: { $0.contains("/") && !$0.contains(" ") && !$0.contains("=") }) ?? ""
            currentLauncher = curComp

            var seen = Set<String>()
            var options: [LauncherOption] = []

            func addOption(_ comp: String) {
                let clean = comp.trimmingCharacters(in: .whitespacesAndNewlines)
                    .trimmingCharacters(in: CharacterSet(charactersIn: ":,;()[]"))
                guard clean.contains("/"),
                      !clean.contains(" "),
                      !clean.hasPrefix("priority="),
                      !clean.hasPrefix("name="),
                      !clean.hasPrefix("/"),
                      !clean.hasPrefix("android/"),
                      !seen.contains(clean) else { return }
                let pkg = String(clean.split(separator: "/").first ?? "")
                guard pkg.contains("."), !pkg.isEmpty else { return }
                seen.insert(clean)
                options.append(LauncherOption(component: clean, packageName: pkg))
            }

            // Chiến lược 1: pm query-activities (Android 8+)
            let q1 = (try? await activeClient.executeShell("pm query-activities --brief -a android.intent.action.MAIN -c android.intent.category.HOME 2>/dev/null", timeout: 10)) ?? ""
            for line in q1.components(separatedBy: .newlines) { addOption(line) }

            // Chiến lược 2: cmd package query-activities
            if options.isEmpty {
                let q2 = (try? await activeClient.executeShell("cmd package query-activities --brief -a android.intent.action.MAIN -c android.intent.category.HOME 2>/dev/null", timeout: 10)) ?? ""
                for line in q2.components(separatedBy: .newlines) { addOption(line) }
            }

            // Chiến lược 3: Quét trực tiếp dumpsys package tìm mọi activity có CATEGORY_HOME (chạy tốt trên Android 7.1 TX3mini!)
            let dumpOut = (try? await activeClient.executeShell(
                "dumpsys package resolvers 2>/dev/null | grep -B 6 -A 2 'android.intent.category.HOME' | grep -oE '[a-zA-Z0-9_.]+/[a-zA-Z0-9_.$]+' | sort -u",
                timeout: 12
            )) ?? ""
            for line in dumpOut.components(separatedBy: .newlines) { addOption(line) }

            // Chiến lược 4: Nếu vẫn ít kết quả, quét toàn bộ package có tên chứa launcher/home/hotel/oranth/leanback
            let pkgOut = (try? await activeClient.executeShell("pm list packages 2>/dev/null", timeout: 10)) ?? ""
            let allPkgs = pkgOut.components(separatedBy: .newlines)
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { $0.hasPrefix("package:") }
                .map { String($0.dropFirst(8)).trimmingCharacters(in: .whitespaces) }

            let candidateKeywords = ["launcher", "tvhome", "leanback", "oranth", "stv.hotel", "home", "cleanyourtv", "fancylauncher", "atv"]
            let candidates = allPkgs.filter { pkg in
                let lower = pkg.lowercased()
                return Self.defaultLauncherPackages.contains(pkg) || candidateKeywords.contains(where: { lower.contains($0) })
            }
            for pkg in candidates where !options.contains(where: { $0.packageName == pkg }) {
                let resolved = (try? await activeClient.executeShell(
                    "cmd package resolve-activity --brief \(pkg) 2>/dev/null | tail -n 1",
                    timeout: 5
                )) ?? ""
                let comp = resolved.trimmingCharacters(in: .whitespacesAndNewlines)
                if comp.contains("/") && comp.hasPrefix(pkg) {
                    addOption(comp)
                } else {
                    let actDump = (try? await activeClient.executeShell(
                        "dumpsys package \(pkg) 2>/dev/null | grep -m 1 -oE '\(pkg)/[a-zA-Z0-9_.$]+'",
                        timeout: 5
                    )) ?? ""
                    let firstAct = actDump.components(separatedBy: .newlines).first?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                    if firstAct.contains("/") {
                        addOption(firstAct)
                    } else if pkg == "com.stv.hotel" {
                        addOption("com.stv.hotel/.MainActivity")
                    }
                }
            }

            options.sort { $0.component < $1.component }
            launcherOptions = options
            let msg = options.isEmpty
                ? "Không tìm thấy ứng dụng Launcher nào. Hãy thử Làm mới lại."
                : "Tìm thấy \(options.count) ứng dụng có Launcher."
            log(.info, msg)
            return (!options.isEmpty, msg)
        } catch {
            let msg = "Lỗi quét Launcher: \(error.localizedDescription)"
            log(.error, msg)
            return (false, msg)
        }
    }

    private func detectActiveHomeComponent(using activeClient: DirectADBClient) async -> String {
        let probes = [
            "cmd package resolve-activity --brief -a android.intent.action.MAIN -c android.intent.category.HOME 2>/dev/null | tail -n 1",
            "dumpsys activity activities 2>/dev/null | grep -m1 -E 'mResumedActivity|mFocusedActivity' | grep -oE '[a-zA-Z0-9_.]+/[a-zA-Z0-9_.$]+' | head -n 1",
            "dumpsys window windows 2>/dev/null | grep -m1 mCurrentFocus | grep -oE '[a-zA-Z0-9_.]+/[a-zA-Z0-9_.$]+' | head -n 1"
        ]
        for cmd in probes {
            let out = (try? await activeClient.executeShell(cmd, timeout: 6)) ?? ""
            let cleaned = out.trimmingCharacters(in: .whitespacesAndNewlines)
            if cleaned.contains("/") && !cleaned.contains(" ") && !cleaned.hasPrefix("android/") {
                return cleaned
            }
        }
        return ""
    }

    func setDefaultLauncher(component: String, disableDefaults: Bool) async -> (Bool, String) {
        guard let box = connectedBox else {
            return (false, "Hãy kết nối ADB trước khi đổi Launcher.")
        }
        let targetPkg = String(component.split(separator: "/").first ?? "")

        do {
            let activeClient: DirectADBClient
            if let existing = client, existing.isConnected {
                activeClient = existing
            } else {
                let fresh = try await makeClient(host: box.host, port: box.port, timeout: 10)
                client = fresh
                activeClient = fresh
            }

            // Bước 1: Xác định chuẩn Launcher đang chạy hiện tại
            let detectedBefore = await detectActiveHomeComponent(using: activeClient)
            let detectedPkg = String(detectedBefore.split(separator: "/").first ?? "")
            if !detectedBefore.isEmpty {
                currentLauncher = detectedBefore
            }

            var toDisable: [String] = []
            if disableDefaults {
                if !detectedPkg.isEmpty && detectedPkg != targetPkg && detectedPkg != "android" && detectedPkg != "com.android.settings" {
                    toDisable.append(detectedPkg)
                }
                for pkg in Self.defaultLauncherPackages where pkg != targetPkg && !toDisable.contains(pkg) {
                    toDisable.append(pkg)
                }
            }

            var reportLines: [String] = []
            if !detectedBefore.isEmpty {
                reportLines.append("Launcher gốc xác định được: \(detectedBefore)")
            }

            // Bước 2: Tắt launcher gốc đã xác định
            for pkg in toDisable {
                let cmd = "pm disable-user --user 0 \(pkg)"
                log(.command, "adb shell \(cmd)", command: cmd)
                let out = (try? await activeClient.executeShell(cmd, timeout: 8)) ?? ""
                let trimmed = out.trimmingCharacters(in: .whitespacesAndNewlines)
                reportLines.append("• \(cmd)" + (trimmed.isEmpty ? "" : " → \(trimmed)"))
            }

            // Bước 3: Đặt launcher mới làm Home mặc định
            let setCmd = "cmd package set-home-activity \(component)"
            log(.command, "adb shell \(setCmd)", command: setCmd)
            let setOut = (try? await activeClient.executeShell(setCmd, timeout: 10)) ?? ""
            let setTrimmed = setOut.trimmingCharacters(in: .whitespacesAndNewlines)
            let setFailed = setTrimmed.localizedCaseInsensitiveContains("error") || setTrimmed.localizedCaseInsensitiveContains("exception") || setTrimmed.localizedCaseInsensitiveContains("unknown")
            reportLines.append("\(setFailed ? "✗" : "✓") \(setCmd)" + (setTrimmed.isEmpty ? "" : " → \(setTrimmed)"))

            // Bước 4: Kiểm tra xác nhận lại Launcher hiện tại sau khi đổi
            let verifiedAfter = await detectActiveHomeComponent(using: activeClient)
            if !verifiedAfter.isEmpty {
                currentLauncher = verifiedAfter
                reportLines.append("Kiểm tra sau khi đổi: \(verifiedAfter)")
            } else if !setFailed {
                currentLauncher = component
            }

            let ok = !setFailed
            if ok {
                log(.output, "Đã đặt Launcher mặc định: \(component)")
                return (true, "Đã xác định & chuyển sang \(component)\n\n" + reportLines.joined(separator: "\n"))
            }
            log(.error, "Đặt Launcher thất bại: \(component)")
            return (false, "Không đặt được Launcher \(component)\n\n" + reportLines.joined(separator: "\n"))
        } catch {
            let msg = "Lỗi đổi Launcher: \(error.localizedDescription)"
            log(.error, msg)
            return (false, msg)
        }
    }

    func enableDefaultLaunchers() async -> (Bool, String) {
        guard let box = connectedBox else {
            return (false, "Hãy kết nối ADB trước.")
        }
        do {
            let activeClient: DirectADBClient
            if let existing = client, existing.isConnected {
                activeClient = existing
            } else {
                let fresh = try await makeClient(host: box.host, port: box.port, timeout: 10)
                client = fresh
                activeClient = fresh
            }
            var lines: [String] = []
            for pkg in Self.defaultLauncherPackages {
                let cmd = "pm enable \(pkg)"
                let out = (try? await activeClient.executeShell(cmd, timeout: 8)) ?? ""
                let trimmed = out.trimmingCharacters(in: .whitespacesAndNewlines)
                lines.append("• \(cmd)" + (trimmed.isEmpty ? "" : " → \(trimmed)"))
            }
            log(.info, "Đã gửi lệnh bật lại các Launcher gốc.")
            return (true, lines.joined(separator: "\n"))
        } catch {
            return (false, error.localizedDescription)
        }
    }

    // MARK: - tvOS / tvMacOS Launcher (techgenius1/tvOS-Launcher)

    static let tvOSLauncherPackage = "com.techgenius.tvoslauncher"
    static let tvOSLauncherMainComponent = "com.techgenius.tvoslauncher/.MainActivity"
    private static let tvOSLauncherReleasesAPI = "https://api.github.com/repos/techgenius1/tvOS-Launcher/releases/latest"
    private static let tvOSLauncherFallbackURL = "https://github.com/techgenius1/tvOS-Launcher/releases/download/v2.5.0/tvOS-Launcher-v2.5.0.apk"
    private static let tvOSLauncherCacheFile = "tvOS-Launcher-latest.apk"

    private static var tvOSLauncherCacheURL: URL {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return docs.appendingPathComponent(tvOSLauncherCacheFile)
    }

    private func fetchLatestTVOSLauncherAPK() async -> (data: Data, label: String, fromCache: Bool)? {
        var downloadURL = URL(string: Self.tvOSLauncherFallbackURL)
        var versionLabel = "v2.5.0"

        // Bước 1: Thử lấy bản mới nhất từ GitHub Releases API
        if let apiURL = URL(string: Self.tvOSLauncherReleasesAPI) {
            var req = URLRequest(url: apiURL, timeoutInterval: 15)
            req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
            req.setValue("DTS-ADB-iOS/1.0", forHTTPHeaderField: "User-Agent")
            if let (metaData, resp) = try? await URLSession.shared.data(for: req),
               let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode),
               let json = try? JSONSerialization.jsonObject(with: metaData) as? [String: Any] {
                if let tag = json["tag_name"] as? String, !tag.isEmpty {
                    versionLabel = tag
                }
                if let assets = json["assets"] as? [[String: Any]],
                   let apkAsset = assets.first(where: { (($0["name"] as? String) ?? "").lowercased().hasSuffix(".apk") }),
                   let urlString = apkAsset["browser_download_url"] as? String,
                   let parsed = URL(string: urlString) {
                    downloadURL = parsed
                }
            }
        }

        // Bước 2: Tải file APK trực tiếp từ GitHub
        if let url = downloadURL {
            tvOSLauncherProgressText = "Đang tải tvOS-Launcher \(versionLabel)…"
            var dlReq = URLRequest(url: url, timeoutInterval: 90)
            dlReq.setValue("DTS-ADB-iOS/1.0", forHTTPHeaderField: "User-Agent")
            if let (apkData, resp) = try? await URLSession.shared.data(for: dlReq),
               let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode),
               apkData.count > 100_000,
               apkData.prefix(2) == Data([0x50, 0x4B]) {
                try? apkData.write(to: Self.tvOSLauncherCacheURL, options: .atomic)
                tvOSLauncherLatestVersion = versionLabel
                return (apkData, versionLabel, false)
            }
        }

        // Bước 3: Fallback sang bản cache đã tải trước đó trên iPhone nếu offline
        if let cached = try? Data(contentsOf: Self.tvOSLauncherCacheURL),
           cached.count > 100_000,
           cached.prefix(2) == Data([0x50, 0x4B]) {
            let label = tvOSLauncherLatestVersion.isEmpty ? "bản lưu trên máy" : "\(tvOSLauncherLatestVersion) (cache)"
            return (cached, label, true)
        }
        return nil
    }

    func installTVOSLauncher(disableCurrentHome: Bool, grantOptionalPermissions: Bool = true) async -> (Bool, String) {
        guard connectedBox != nil else {
            return (false, "Hãy kết nối ADB trước khi cài tvOS / tvMacOS Launcher.")
        }
        isInstallingTVOSLauncher = true
        tvOSLauncherProgressText = "Đang kiểm tra bản phát hành mới nhất…"
        defer {
            isInstallingTVOSLauncher = false
            tvOSLauncherProgressText = ""
        }

        guard let fetched = await fetchLatestTVOSLauncherAPK() else {
            let msg = "Không tải được APK tvOS-Launcher từ GitHub và chưa có bản lưu trên iPhone. Hãy kiểm tra mạng hoặc dùng nút Chọn file .apk sẵn."
            log(.error, msg)
            return (false, msg)
        }

        let sourceNote = fetched.fromCache
            ? "Dùng bản cache đã lưu (\(fetched.label))"
            : "Đã tải từ GitHub (\(fetched.label))"
        return await finalizeTVOSLauncherInstall(
            data: fetched.data,
            fileName: "tvos-launcher.apk",
            sourceNote: sourceNote,
            disableCurrentHome: disableCurrentHome,
            grantOptionalPermissions: grantOptionalPermissions
        )
    }

    func installTVOSLauncherFromLocalAPK(
        data: Data,
        fileName: String,
        disableCurrentHome: Bool,
        grantOptionalPermissions: Bool = true
    ) async -> (Bool, String) {
        guard connectedBox != nil else {
            return (false, "Hãy kết nối ADB trước khi cài tvOS / tvMacOS Launcher.")
        }
        isInstallingTVOSLauncher = true
        tvOSLauncherProgressText = "Đang chuẩn bị \(fileName)…"
        defer {
            isInstallingTVOSLauncher = false
            tvOSLauncherProgressText = ""
        }
        return await finalizeTVOSLauncherInstall(
            data: data,
            fileName: fileName,
            sourceNote: "Tệp local: \(fileName)",
            disableCurrentHome: disableCurrentHome,
            grantOptionalPermissions: grantOptionalPermissions
        )
    }

    private func finalizeTVOSLauncherInstall(
        data: Data,
        fileName: String,
        sourceNote: String,
        disableCurrentHome: Bool,
        grantOptionalPermissions: Bool
    ) async -> (Bool, String) {
        guard let box = connectedBox else {
            return (false, "Mất kết nối ADB.")
        }
        let remotePath = "/data/local/tmp/tvos-launcher.apk"
        var lines: [String] = [sourceNote]

        do {
            let activeClient: DirectADBClient
            if let existing = client, existing.isConnected {
                activeClient = existing
            } else {
                let fresh = try await makeClient(host: box.host, port: box.port, timeout: 15)
                client = fresh
                activeClient = fresh
            }

            // 1. Xác định Launcher gốc đang chạy TRƯỚC khi cài/tắt
            tvOSLauncherProgressText = "Đang xác định Launcher gốc trên Box…"
            let detectedBefore = await detectActiveHomeComponent(using: activeClient)
            let detectedPkg = String(detectedBefore.split(separator: "/").first ?? "")
            if !detectedBefore.isEmpty {
                currentLauncher = detectedBefore
                lines.append("Launcher gốc phát hiện: \(detectedBefore)")
            }

            // 2. Đẩy file APK lên Box qua sync:
            tvOSLauncherProgressText = "Đang gửi APK lên Box (\(max(1, data.count / 1024)) KB)…"
            try await activeClient.pushFile(data: data, remotePath: remotePath)

            // 3. Cài đặt APK
            tvOSLauncherProgressText = "Đang cài đặt tvOS / tvMacOS Launcher…"
            let installCmd = "pm install -r -d \(remotePath)"
            log(.command, "adb shell \(installCmd)", command: installCmd)
            let installOut = try await activeClient.executeShell(installCmd, timeout: 120)
            _ = try? await activeClient.executeShell("rm -f \(remotePath)", timeout: 8)
            let installTrimmed = installOut.trimmingCharacters(in: .whitespacesAndNewlines)

            guard installTrimmed.localizedCaseInsensitiveContains("Success") else {
                log(.error, "Cài tvOS-Launcher thất bại: \(installTrimmed)")
                return (false, "Cài đặt thất bại: \(installTrimmed.isEmpty ? "Không có phản hồi" : installTrimmed)")
            }
            lines.append("✓ Cài đặt APK thành công")

            // 4. Cấp các quyền khuyến nghị cho tvOS-Launcher (không làm fail nếu Android 7.1 không hỗ trợ)
            if grantOptionalPermissions {
                tvOSLauncherProgressText = "Đang cấp quyền hiển thị & thông báo…"
                let permCmds = [
                    "pm grant \(Self.tvOSLauncherPackage) android.permission.ACCESS_FINE_LOCATION",
                    "cmd notification allow_listener \(Self.tvOSLauncherPackage)/\(Self.tvOSLauncherPackage).MediaWatchService",
                    "dpm set-active-admin \(Self.tvOSLauncherPackage)/.SleepReceiver\\$Admin"
                ]
                var granted = 0
                for cmd in permCmds {
                    let out = (try? await activeClient.executeShell(cmd, timeout: 8)) ?? ""
                    let low = out.lowercased()
                    if !low.contains("error") && !low.contains("exception") && !low.contains("unknown") {
                        granted += 1
                    }
                }
                lines.append("• Đã gửi lệnh cấp quyền tuỳ chọn (\(granted)/\(permCmds.count) OK)")
            }

            // 5. Xác định component HOME của tvOS-Launcher
            var targetComponent = Self.tvOSLauncherMainComponent
            let resolveOut = (try? await activeClient.executeShell(
                "cmd package resolve-activity --brief -a android.intent.action.MAIN -c android.intent.category.HOME \(Self.tvOSLauncherPackage) 2>/dev/null | tail -n 1",
                timeout: 8
            )) ?? ""
            let resolved = resolveOut.trimmingCharacters(in: .whitespacesAndNewlines)
            if resolved.contains("/") && resolved.hasPrefix(Self.tvOSLauncherPackage) && !resolved.contains(" ") {
                targetComponent = resolved
            }

            // 6. Tắt launcher gốc ĐÃ XÁC ĐỊNH (nếu bật tuỳ chọn)
            if disableCurrentHome {
                tvOSLauncherProgressText = "Đang tắt Launcher gốc đã xác định…"
                var toDisable: [String] = []
                if !detectedPkg.isEmpty && detectedPkg != Self.tvOSLauncherPackage && detectedPkg != "android" && detectedPkg != "com.android.settings" {
                    toDisable.append(detectedPkg)
                }
                for pkg in Self.defaultLauncherPackages where pkg != Self.tvOSLauncherPackage && !toDisable.contains(pkg) {
                    toDisable.append(pkg)
                }
                for pkg in toDisable {
                    let cmd = "pm disable-user --user 0 \(pkg)"
                    log(.command, "adb shell \(cmd)", command: cmd)
                    _ = try? await activeClient.executeShell(cmd, timeout: 8)
                }
                lines.append("• Đã tắt Launcher gốc (\(toDisable.count) gói)")
            }

            // 7. Đặt làm Home mặc định & xác nhận lại
            tvOSLauncherProgressText = "Đang đặt tvOS / tvMacOS làm Home mặc định…"
            let setCmd = "cmd package set-home-activity \(targetComponent)"
            log(.command, "adb shell \(setCmd)", command: setCmd)
            let setOut = (try? await activeClient.executeShell(setCmd, timeout: 10)) ?? ""
            let setTrimmed = setOut.trimmingCharacters(in: .whitespacesAndNewlines)
            let setFailed = setTrimmed.localizedCaseInsensitiveContains("error") || setTrimmed.localizedCaseInsensitiveContains("exception")
            lines.append("\(setFailed ? "✗" : "✓") \(setCmd)")

            let verifiedAfter = await detectActiveHomeComponent(using: activeClient)
            if !verifiedAfter.isEmpty {
                currentLauncher = verifiedAfter
                lines.append("Kiểm tra sau khi đổi: \(verifiedAfter)")
            } else if !setFailed {
                currentLauncher = targetComponent
            }

            // 8. Mở ngay giao diện tvOS / tvMacOS lên TV
            _ = try? await activeClient.executeShell("am start -n \(targetComponent)", timeout: 8)
            log(.output, "Đã cài & kích hoạt tvOS / tvMacOS Launcher.")
            return (true, "Đã cài tvOS / tvMacOS Launcher & chuyển Home!\n\n" + lines.joined(separator: "\n"))
        } catch {
            let msg = "Lỗi cài tvOS-Launcher: \(error.localizedDescription)"
            log(.error, msg)
            return (false, msg)
        }
    }

    func uninstallTVOSLauncherAndRestore() async -> (Bool, String) {
        guard let box = connectedBox else {
            return (false, "Hãy kết nối ADB trước.")
        }
        isInstallingTVOSLauncher = true
        tvOSLauncherProgressText = "Đang khôi phục Launcher gốc & gỡ tvOS-Launcher…"
        defer {
            isInstallingTVOSLauncher = false
            tvOSLauncherProgressText = ""
        }
        do {
            let activeClient: DirectADBClient
            if let existing = client, existing.isConnected {
                activeClient = existing
            } else {
                let fresh = try await makeClient(host: box.host, port: box.port, timeout: 12)
                client = fresh
                activeClient = fresh
            }
            var lines: [String] = []
            for pkg in Self.defaultLauncherPackages {
                let out = (try? await activeClient.executeShell("pm enable \(pkg)", timeout: 8)) ?? ""
                let trimmed = out.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty {
                    lines.append("• pm enable \(pkg) → \(trimmed)")
                }
            }
            let unOut = (try? await activeClient.executeShell("pm uninstall \(Self.tvOSLauncherPackage)", timeout: 15)) ?? ""
            lines.append("• Gỡ \(Self.tvOSLauncherPackage): \(unOut.trimmingCharacters(in: .whitespacesAndNewlines))")

            let verified = await detectActiveHomeComponent(using: activeClient)
            currentLauncher = verified
            if !verified.isEmpty {
                lines.append("Launcher hiện tại: \(verified)")
            }
            log(.info, "Đã gỡ tvOS-Launcher và khôi phục Launcher gốc.")
            return (true, lines.joined(separator: "\n"))
        } catch {
            let msg = "Lỗi khôi phục: \(error.localizedDescription)"
            log(.error, msg)
            return (false, msg)
        }
    }

    // MARK: - Nguồn & Khởi động Box (Mục 3)

    func rebootBox() async -> (Bool, String) {
        guard let _ = await runRawShell("reboot", recordHistory: false) else {
            return (false, "Không gửi được lệnh khởi động lại. Hãy kiểm tra kết nối ADB.")
        }
        return (true, "Đã gửi lệnh khởi động lại (reboot) tới Android Box.")
    }

    func rebootRecovery() async -> (Bool, String) {
        guard let _ = await runRawShell("reboot recovery", recordHistory: false) else {
            return (false, "Không gửi được lệnh vào Recovery. Hãy kiểm tra kết nối ADB.")
        }
        return (true, "Đã gửi lệnh khởi động vào chế độ Recovery.")
    }

    func toggleScreenPower() async -> (Bool, String) {
        guard let res = await runRawShell("input keyevent 26", recordHistory: false) else {
            return (false, "Không gửi được phím nguồn tới Box.")
        }
        return (res.succeeded, res.succeeded ? "Đã gửi phím Tắt/Bật màn hình (KEYCODE_POWER)." : "Gửi phím nguồn thất bại.")
    }

    // MARK: - CleanYourTV (tùy biến cho Android TV Box)

    func scanCleanYourTV() async -> (Bool, String) {
        guard let box = connectedBox else {
            return (false, "Hãy kết nối ADB trước khi quét CleanYourTV.")
        }
        isScanningCleanTV = true
        defer { isScanningCleanTV = false }

        // Danh sách mẫu gói rác / quảng cáo / theo dõi phổ biến trên Android TV & TV Box Trung Quốc (không động vào hệ thống lõi)
        let rules: [(match: String, reason: String)] = [
            ("com.kingroot.", "Dịch vụ KingRoot / trợ năng gây đọc YouTube"),
            ("com.adups.", "Gói cập nhật / thu thập dữ liệu Adups"),
            ("com.google.android.tvrecommendations", "Hàng gợi ý & quảng cáo màn hình chính"),
            ("com.google.android.leanbacklauncher.recommendations", "Gợi ý nội dung Leanback"),
            ("com.google.android.tungsten.setupwraith", "Trình hướng dẫn cài đặt thừa"),
            ("com.google.android.feedback", "Gửi báo cáo phản hồi ẩn"),
            ("com.google.android.partnersetup", "Cấu hình đối tác / telemetry"),
            ("com.android.printspooler", "Dịch vụ in ấn không dùng trên TV Box"),
            ("com.android.dreams.", "Bảo vệ màn hình mặc định ít dùng"),
            ("com.droidlogic.appinstall", "Trình tự cài app rác (Amlogic)"),
            ("com.oranth.tvlauncher", "Launcher gốc Oranth (TV)"),
            ("com.oranth.launcher", "Launcher gốc Oranth"),
            ("com.android.launcher", "Launcher Android mặc định"),
            ("fota", "Dịch vụ OTA/FOTA chạy nền"),
            ("telemetry", "Thu thập dữ liệu telemetry"),
            ("analytics", "Phân tích / theo dõi hành vi"),
            ("adservice", "Dịch vụ quảng cáo"),
            ("screensaver", "Trình bảo vệ màn hình thừa")
        ]
        let protectedPrefixes = [
            "android",
            "com.android.settings",
            "com.android.systemui",
            "com.android.shell",
            "com.android.webview",
            "com.android.vending",
            "com.google.android.gms",
            "com.google.android.gsf",
            "com.android.inputmethod",
            "com.android.providers.",
            "com.stv."
        ]

        do {
            let activeClient: DirectADBClient
            if let existing = client, existing.isConnected {
                activeClient = existing
            } else {
                let fresh = try await makeClient(host: box.host, port: box.port, timeout: 10)
                client = fresh
                activeClient = fresh
            }
            let out = try await activeClient.executeShell("pm list packages -e", timeout: 12)
            let enabledPkgs = out.components(separatedBy: .newlines)
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { $0.hasPrefix("package:") }
                .map { String($0.dropFirst(8)).trimmingCharacters(in: .whitespaces) }
                .sorted()

            var found: [CleanTVItem] = []
            for pkg in enabledPkgs {
                let lower = pkg.lowercased()
                if protectedPrefixes.contains(where: { lower == $0 || lower.hasPrefix($0) }) {
                    continue
                }
                if let hit = rules.first(where: { lower.contains($0.match) }) {
                    found.append(CleanTVItem(packageName: pkg, reason: hit.reason, isSelected: true))
                }
            }
            cleanTVItems = found
            let msg = found.isEmpty
                ? "Box này khá sạch, không phát hiện gói rác/quảng cáo nào khớp bộ lọc CleanYourTV."
                : "Phát hiện \(found.count) gói có thể tắt an toàn (không xoá, khôi phục được 100%)."
            log(.info, msg)
            return (true, msg)
        } catch {
            let msg = "Lỗi quét CleanYourTV: \(error.localizedDescription)"
            log(.error, msg)
            return (false, msg)
        }
    }

    func toggleCleanTVItem(_ pkg: String) {
        if let idx = cleanTVItems.firstIndex(where: { $0.packageName == pkg }) {
            cleanTVItems[idx].isSelected.toggle()
        }
    }

    func setAllCleanTVSelected(_ value: Bool) {
        for i in cleanTVItems.indices {
            cleanTVItems[i].isSelected = value
        }
    }

    func applyCleanYourTV() async -> (Bool, String) {
        guard let box = connectedBox else {
            return (false, "Hãy kết nối ADB trước.")
        }
        let targets = cleanTVItems.filter(\.isSelected).map(\.packageName)
        guard !targets.isEmpty else {
            return (false, "Hãy tích chọn ít nhất 1 gói cần tắt.")
        }
        isRunningCleanTV = true
        defer { isRunningCleanTV = false }

        do {
            let activeClient: DirectADBClient
            if let existing = client, existing.isConnected {
                activeClient = existing
            } else {
                let fresh = try await makeClient(host: box.host, port: box.port, timeout: 10)
                client = fresh
                activeClient = fresh
            }
            var disabledNow: [String] = []
            var lines: [String] = []
            for pkg in targets {
                let cmd = "pm disable-user --user 0 \(pkg)"
                let out = (try? await activeClient.executeShell(cmd, timeout: 8)) ?? ""
                let trimmed = out.trimmingCharacters(in: .whitespacesAndNewlines)
                let ok = !trimmed.localizedCaseInsensitiveContains("error") && !trimmed.localizedCaseInsensitiveContains("exception")
                if ok {
                    disabledNow.append(pkg)
                    lines.append("✓ Đã tắt: \(pkg)")
                } else {
                    lines.append("✗ Lỗi: \(pkg) (\(trimmed))")
                }
            }
            let merged = Array(Set(lastDisabledCleanTVPackages + disabledNow)).sorted()
            lastDisabledCleanTVPackages = merged
            UserDefaults.standard.set(merged, forKey: "adbbox.cleantv.disabled.v1")
            cleanTVItems.removeAll { disabledNow.contains($0.packageName) }
            let summary = "Đã tắt \(disabledNow.count)/\(targets.count) gói theo chế độ CleanYourTV.\n\n" + lines.joined(separator: "\n")
            log(.output, summary)
            return (disabledNow.count > 0, summary)
        } catch {
            return (false, "Lỗi CleanYourTV: \(error.localizedDescription)")
        }
    }

    func restoreCleanYourTV() async -> (Bool, String) {
        guard let box = connectedBox else {
            return (false, "Hãy kết nối ADB trước.")
        }
        let targets = lastDisabledCleanTVPackages
        guard !targets.isEmpty else {
            return (false, "Chưa có gói nào được tắt bởi CleanYourTV để khôi phục.")
        }
        isRunningCleanTV = true
        defer { isRunningCleanTV = false }

        do {
            let activeClient: DirectADBClient
            if let existing = client, existing.isConnected {
                activeClient = existing
            } else {
                let fresh = try await makeClient(host: box.host, port: box.port, timeout: 10)
                client = fresh
                activeClient = fresh
            }
            var lines: [String] = []
            for pkg in targets {
                let out = (try? await activeClient.executeShell("pm enable \(pkg)", timeout: 8)) ?? ""
                let trimmed = out.trimmingCharacters(in: .whitespacesAndNewlines)
                lines.append("• pm enable \(pkg)" + (trimmed.isEmpty ? "" : " → \(trimmed)"))
            }
            lastDisabledCleanTVPackages = []
            UserDefaults.standard.removeObject(forKey: "adbbox.cleantv.disabled.v1")
            let msg = "Đã bật lại \(targets.count) gói CleanYourTV.\n\n" + lines.joined(separator: "\n")
            log(.info, msg)
            return (true, msg)
        } catch {
            return (false, "Lỗi khôi phục CleanYourTV: \(error.localizedDescription)")
        }
    }

    /// Chạy hàng loạt phím tắt Tắt YT đọc trên nhiều Box
    func runBatchMuteYouTube(
        boxes: [AndroidBox],
        onResult: @escaping (AndroidBox, Bool, String?) -> Void
    ) async {
        guard !isBatchRunning, !boxes.isEmpty else { return }
        isBatchRunning = true
        defer {
            isBatchRunning = false
            batchProgressText = ""
        }

        var okCount = 0
        for (idx, box) in boxes.enumerated() {
            batchProgressText = "Đang chạy \(idx + 1)/\(boxes.count): \(box.host)"
            log(.info, "Hàng loạt [\(idx + 1)/\(boxes.count)]: \(box.address)")
            let connected = await connect(to: box)
            guard connected else {
                onResult(box, false, nil)
                continue
            }
            let mac = await fetchMACAddress()
            let ok = (await runRawShell(Self.muteYouTubeCommand, recordHistory: true))?.succeeded ?? false
            if ok { okCount += 1 }
            onResult(box, ok, mac)
        }
        log(.info, "Hoàn tất chạy hàng loạt: \(okCount)/\(boxes.count) Box OK.")
    }

    private static func extractBestMAC(from raw: String) -> String? {
        let pattern = "([0-9A-Fa-f]{2}:){5}[0-9A-Fa-f]{2}"
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }

        func findValid(in text: String, allowPlaceholder: Bool) -> String? {
            let range = NSRange(text.startIndex..., in: text)
            for match in regex.matches(in: text, range: range) {
                guard let r = Range(match.range, in: text) else { continue }
                let mac = String(text[r]).uppercased()
                if mac == "00:00:00:00:00:00" || mac == "FF:FF:FF:FF:FF:FF" { continue }
                if !allowPlaceholder && mac == "02:00:00:00:00:00" { continue }
                return mac
            }
            return nil
        }

        let lines = raw.components(separatedBy: .newlines)
        let ethLine = lines.first(where: { $0.hasPrefix("ETH=") }) ?? ""
        let bootLine = lines.first(where: { $0.hasPrefix("BOOT=") }) ?? ""
        let wlanLine = lines.first(where: { $0.hasPrefix("WLAN=") }) ?? ""

        return findValid(in: ethLine, allowPlaceholder: false)
            ?? findValid(in: bootLine, allowPlaceholder: false)
            ?? findValid(in: wlanLine, allowPlaceholder: false)
            ?? findValid(in: raw, allowPlaceholder: false)
            ?? findValid(in: raw, allowPlaceholder: true)
    }

    /// Chạy lệnh shell trực tiếp cho AirDroidAutomator (tự kết nối lại 1 lần nếu socket TCP cũ bị đóng).
    func runAutomationShell(_ command: String, timeout: TimeInterval = 25) async throws -> String {
        guard let box = connectedBox else {
            throw NSError(domain: "DTS.ADB", code: -1, userInfo: [NSLocalizedDescriptionKey: "Hãy kết nối Android Box trước."])
        }
        do {
            let activeClient: DirectADBClient
            if let existing = client, existing.isConnected {
                activeClient = existing
            } else {
                let fresh = try await makeClient(host: box.host, port: box.port, timeout: 15)
                client = fresh
                activeClient = fresh
            }
            return try await activeClient.executeShell(command, timeout: timeout)
        } catch {
            client?.close()
            let fresh = try await makeClient(host: box.host, port: box.port, timeout: 15)
            client = fresh
            return try await fresh.executeShell(command, timeout: timeout)
        }
    }

    func execute(_ rawCommand: String) async {
        let command = Self.normalizedShellCommand(rawCommand)
        guard !command.isEmpty else {
            log(.warning, "Bỏ qua lệnh rỗng.")
            return
        }
        _ = await runRawShell(command, recordHistory: true)
    }

    private struct RawShellResult {
        let output: String
        let succeeded: Bool
    }

    private func runRawShell(_ command: String, recordHistory: Bool) async -> RawShellResult? {
        guard let box = connectedBox else {
            let msg = "error: no devices/emulators found"
            lastError = "Hãy kết nối Android Box trước khi gửi lệnh."
            log(.error, msg, command: "adb shell \(command)")
            return nil
        }
        guard !isExecuting else {
            log(.warning, "Đang thực thi lệnh khác, vui lòng đợi.", command: command)
            return nil
        }

        isExecuting = true
        lastError = nil
        let cmdDisplay = "adb shell \(command)"
        liveBoxOutput = "C:\\> \(cmdDisplay)"
        let start = Date()
        log(.command, cmdDisplay, command: cmdDisplay)
        defer { isExecuting = false }

        do {
            let activeClient: DirectADBClient
            if let existing = client, existing.isConnected {
                activeClient = existing
            } else {
                let fresh = try await makeClient(host: box.host, port: box.port, timeout: 15)
                client = fresh
                activeClient = fresh
            }
            let outputText = try await activeClient.executeShell(command, timeout: 20)
            return finishSuccess(command: command, cmdDisplay: cmdDisplay, outputText: outputText, start: start, recordHistory: recordHistory)
        } catch {
            // Tự kết nối lại 1 lần nếu Box đóng socket TCP cũ
            do {
                client?.close()
                client = nil
                let fresh = try await makeClient(host: box.host, port: box.port, timeout: 15)
                client = fresh
                let outputText = try await fresh.executeShell(command, timeout: 20)
                return finishSuccess(command: command, cmdDisplay: cmdDisplay, outputText: outputText, start: start, recordHistory: recordHistory)
            } catch let retryError {
                let elapsedMs = Int(Date().timeIntervalSince(start) * 1000)
                let message = Self.friendlyMessage(retryError, address: box.address)
                lastError = message
                liveBoxOutput = "C:\\> \(cmdDisplay)\n\(message)"
                if recordHistory {
                    commandHistory.insert(
                        CommandEntry(command: command, output: message, succeeded: false, exitCode: nil, durationMs: elapsedMs),
                        at: 0
                    )
                }
                log(.error, "\(message) (\(elapsedMs) ms)")
                return nil
            }
        }
    }

    private func finishSuccess(
        command: String,
        cmdDisplay: String,
        outputText: String,
        start: Date,
        recordHistory: Bool
    ) -> RawShellResult {
        let elapsedMs = Int(Date().timeIntervalSince(start) * 1000)
        let cleaned = outputText.trimmingCharacters(in: .whitespacesAndNewlines)
        let hasError = Self.looksLikeError(cleaned)
        let succeeded = !hasError

        let displayOutput = cleaned.isEmpty
            ? "(OK — lệnh đã thực thi, không có văn bản trả về)"
            : cleaned

        liveBoxOutput = "C:\\> \(cmdDisplay)\n\(displayOutput)"

        if recordHistory {
            commandHistory.insert(
                CommandEntry(command: command, output: displayOutput, succeeded: succeeded, exitCode: nil, durationMs: elapsedMs),
                at: 0
            )
            if commandHistory.count > 60 { commandHistory.removeSubrange(60...) }
        }

        log(succeeded ? .output : .error, "\(displayOutput)\n[\(elapsedMs) ms]")
        return RawShellResult(output: cleaned, succeeded: succeeded)
    }

    private static func looksLikeError(_ text: String) -> Bool {
        let patterns = [
            "SecurityException",
            "IllegalArgumentException",
            "Error:",
            "Failure [",
            "Permission denied",
            "inaccessible or not found",
            "Unknown package",
            "not found",
            "unknown command"
        ]
        return patterns.contains { text.localizedCaseInsensitiveContains($0) }
    }

    private static func normalizedShellCommand(_ value: String) -> String {
        var command = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if command.hasPrefix("adb shell ") {
            command = String(command.dropFirst("adb shell ".count)).trimmingCharacters(in: .whitespacesAndNewlines)
        } else if command == "adb shell" {
            return ""
        } else if command.hasPrefix("adb ") {
            let rest = String(command.dropFirst("adb ".count)).trimmingCharacters(in: .whitespacesAndNewlines)
            let knownShellPrefixes = ["getprop", "setprop", "settings", "pm ", "am ", "dumpsys", "echo", "ls", "cat", "rm ", "reboot", "input "]
            if knownShellPrefixes.contains(where: { rest.hasPrefix($0) }) {
                command = rest
            }
        }
        if command.count >= 2,
           ((command.hasPrefix("\"") && command.hasSuffix("\"")) || (command.hasPrefix("'") && command.hasSuffix("'"))) {
            command.removeFirst()
            command.removeLast()
            command = command.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return command
    }

    private static func friendlyMessage(_ error: Error, address: String) -> String {
        let message = error.localizedDescription
        if message.localizedCaseInsensitiveContains("timeout") || message.localizedCaseInsensitiveContains("timed out") {
            return "failed to connect to '\(address)': timeout (kiểm tra IP, cổng và quyền Local Network)"
        }
        if message.localizedCaseInsensitiveContains("authentication") || message.localizedCaseInsensitiveContains("unauthorized") {
            return "cannot authenticate '\(address)': hãy nhấn Allow USB/Network debugging trên Box"
        }
        if message.localizedCaseInsensitiveContains("refused") {
            return "cannot connect to \(address): connection refused (Box chưa mở ADB TCP)"
        }
        if message.localizedCaseInsensitiveContains("no route") || message.localizedCaseInsensitiveContains("unreachable") {
            return "cannot connect to \(address): host unreachable (kiểm tra cùng Wi-Fi)"
        }
        return message
    }
}
