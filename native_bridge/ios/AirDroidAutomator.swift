import Foundation
import Combine

enum AirDroidFlowState: Equatable {
    case idle
    case running
    case waitingEmailVerify
    case done
    case error
}

enum AirDroidStepStatus: Equatable {
    case pending
    case running
    case success
    case skipped
    case warning
    case error

    var icon: String {
        switch self {
        case .pending: return "○"
        case .running: return "⏳"
        case .success: return "✅"
        case .skipped: return "⏭"
        case .warning: return "⚠️"
        case .error: return "❌"
        }
    }
}

struct AirDroidStepReport: Identifiable, Equatable {
    let id: String
    let title: String
    var status: AirDroidStepStatus = .pending
    var detail: String = ""
}

struct AirDroidUiNode {
    let text: String
    let contentDesc: String
    let resourceId: String
    let className: String
    let pkg: String
    let clickable: Bool
    let password: Bool
    let left: Int
    let top: Int
    let right: Int
    let bottom: Int

    var centerX: Int { (left + right) / 2 }
    var centerY: Int { (top + bottom) / 2 }
    var width: Int { max(0, right - left) }
    var height: Int { max(0, bottom - top) }
    var labelLower: String { "\(text) \(contentDesc)".trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
}

private final class UiDumpXMLParser: NSObject, XMLParserDelegate {
    private(set) var nodes: [AirDroidUiNode] = []
    private static let boundsRegex = try? NSRegularExpression(pattern: "\\[(\\d+),(\\d+)\\]\\[(\\d+),(\\d+)\\]")

    static func parse(_ xml: String) -> [AirDroidUiNode] {
        guard let data = xml.data(using: .utf8) else { return [] }
        let delegate = UiDumpXMLParser()
        let parser = XMLParser(data: data)
        parser.delegate = delegate
        parser.parse()
        return delegate.nodes
    }

    func parser(
        _ parser: XMLParser,
        didStartElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?,
        attributes attributeDict: [String: String] = [:]
    ) {
        guard elementName == "node" else { return }
        let bounds = attributeDict["bounds"] ?? ""
        let ns = bounds as NSString
        guard let regex = Self.boundsRegex,
              let match = regex.firstMatch(in: bounds, range: NSRange(location: 0, length: ns.length)),
              match.numberOfRanges == 5,
              let x1 = Int(ns.substring(with: match.range(at: 1))),
              let y1 = Int(ns.substring(with: match.range(at: 2))),
              let x2 = Int(ns.substring(with: match.range(at: 3))),
              let y2 = Int(ns.substring(with: match.range(at: 4))),
              x2 > x1, y2 > y1 else { return }

        nodes.append(AirDroidUiNode(
            text: attributeDict["text"] ?? "",
            contentDesc: attributeDict["content-desc"] ?? "",
            resourceId: attributeDict["resource-id"] ?? "",
            className: attributeDict["class"] ?? "",
            pkg: attributeDict["package"] ?? "",
            clickable: attributeDict["clickable"] == "true",
            password: attributeDict["password"] == "true",
            left: x1, top: y1, right: x2, bottom: y2
        ))
    }
}

/// Tự động hoá AirDroid (com.sand.airdroid) trên iOS qua DirectADBClient — đồng bộ 100% logic với bản Android v2.13.
/// Hỗ trợ: Update(Cancel), Quảng cáo(X/BACK), Storage(Continue/Allow), nút Sign in xanh dưới,
/// Verification Needed(Got it/BACK + đăng nhập lại), Security(OK), Remote Control, Enable + 10s,
/// Still enable, KingRoot(Allow), bấm HOME (keyevent 3) khi xong, và nút "Bỏ qua chờ -> Tiếp".
@MainActor
final class AirDroidAutomator: ObservableObject {
    static let packageName = "com.sand.airdroid"
    private static let dumpPath = "/sdcard/dts_airdroid_ui.xml"
    private static let standardPermissions = [
        "android.permission.CAMERA",
        "android.permission.RECORD_AUDIO",
        "android.permission.READ_EXTERNAL_STORAGE",
        "android.permission.WRITE_EXTERNAL_STORAGE",
        "android.permission.ACCESS_FINE_LOCATION",
        "android.permission.ACCESS_COARSE_LOCATION",
        "android.permission.POST_NOTIFICATIONS"
    ]

    @Published var state: AirDroidFlowState = .idle
    @Published var progress: Double = 0
    @Published var statusLabel: String = ""
    @Published var logs: [String] = []
    @Published var steps: [AirDroidStepReport] = AirDroidAutomator.defaultSteps()
    @Published var showProgressPopup: Bool = false

    private var skipWaitRequested = false
    private var cancelRequested = false

    static func defaultSteps() -> [AirDroidStepReport] {
        [
            AirDroidStepReport(id: "check", title: "1. Kiểm tra gói AirDroid"),
            AirDroidStepReport(id: "launch", title: "2. Mở app & chờ tải giao diện"),
            AirDroidStepReport(id: "popups", title: "3. Đóng Update (Cancel) & quảng cáo (X)"),
            AirDroidStepReport(id: "permission", title: "4. Cấp quyền Storage (Continue / Allow)"),
            AirDroidStepReport(id: "login", title: "5. Vào Me & bấm nút Sign in xanh dưới"),
            AirDroidStepReport(id: "verify", title: "6. Xác nhận Email & Sign in lại"),
            AirDroidStepReport(id: "sec_intro", title: "7. Security & Remote Features (OK)"),
            AirDroidStepReport(id: "remote_row", title: "8. Chọn dòng Remote Control"),
            AirDroidStepReport(id: "enable_wait", title: "9. Enable remote control & chờ 10s"),
            AirDroidStepReport(id: "still_kr", title: "10. Still enable, KingRoot & về Home")
        ]
    }

    private let timeFormatter: DateFormatter = {
        let df = DateFormatter()
        df.dateFormat = "HH:mm:ss"
        return df
    }()

    func requestSkipWait() {
        skipWaitRequested = true
    }

    func requestStop() {
        cancelRequested = true
        skipWaitRequested = true
        state = .idle
        statusLabel = "Đã dừng."
        logs.append("[\(timeFormatter.string(from: Date()))] [STOP] Đã dừng luồng tự động.")
    }

    func resetUI() {
        logs = []
        steps = Self.defaultSteps()
        progress = 0
        statusLabel = ""
        cancelRequested = false
        skipWaitRequested = false
    }

    private func consumeSkipWait() -> Bool {
        if skipWaitRequested {
            skipWaitRequested = false
            return true
        }
        return false
    }

    private func interruptibleSleep(_ seconds: Double) async -> Bool {
        let chunks = max(1, Int((seconds / 0.1).rounded()))
        for _ in 0..<chunks {
            if cancelRequested { return true }
            if consumeSkipWait() { return true }
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
        return consumeSkipWait() || cancelRequested
    }

    private func logStep(_ pct: Int, _ msg: String) {
        logs.append("[\(timeFormatter.string(from: Date()))] [\(pct)%] \(msg)")
    }

    private func updateStep(_ id: String, _ status: AirDroidStepStatus, _ detail: String = "") {
        if let idx = steps.firstIndex(where: { $0.id == id }) {
            steps[idx].status = status
            steps[idx].detail = detail
        }
    }

    private func summarizeScreen(_ nodes: [AirDroidUiNode]) -> String {
        var seen = Set<String>()
        var texts: [String] = []
        for n in nodes {
            let t = n.text.trimmingCharacters(in: .whitespacesAndNewlines)
            let d = n.contentDesc.trimmingCharacters(in: .whitespacesAndNewlines)
            let val = !t.isEmpty ? t : d
            if !val.isEmpty && seen.insert(val).inserted {
                texts.append(val)
                if texts.count >= 12 { break }
            }
        }
        let pkgs = Array(Set(nodes.map(\.pkg).filter { !$0.isEmpty })).prefix(3).joined(separator: ",")
        return "pkg=\(pkgs) | nodes=\(nodes.count) | visible=[\(texts.joined(separator: " / "))]"
    }

    private func hasVisibleContent(_ nodes: [AirDroidUiNode]) -> Bool {
        if nodes.contains(where: { $0.className.lowercased().contains("edittext") }) { return true }
        return nodes.contains(where: {
            !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
            !$0.contentDesc.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        })
    }

    private func escapeInputText(_ raw: String) -> String {
        var out = ""
        let specials = Set("\\\"'`$&|;<>(){}[]*?!~#")
        for ch in raw {
            if ch == " " {
                out += "%s"
            } else if specials.contains(ch) {
                out += "\\\(ch)"
            } else {
                out.append(ch)
            }
        }
        return out
    }

    private func runShell(_ cmd: String, using executor: (String) async throws -> String) async -> Result<String, Error> {
        do {
            let output = try await executor(cmd)
            return .success(output)
        } catch {
            return .failure(error)
        }
    }

    private func dumpUiNodes(pct: Int, using executor: (String) async throws -> String) async -> [AirDroidUiNode] {
        let res = await runShell("uiautomator dump \(Self.dumpPath) 2>&1 && cat \(Self.dumpPath)", using: executor)
        switch res {
        case .failure(let err):
            logStep(pct, "LỖI uiautomator dump: \(err.localizedDescription)")
            return []
        case .success(let out):
            if let r = out.range(of: "<?xml") {
                return UiDumpXMLParser.parse(String(out[r.lowerBound...]))
            }
            if let r = out.range(of: "<hierarchy") {
                return UiDumpXMLParser.parse(String(out[r.lowerBound...]))
            }
            let preview = out.replacingOccurrences(of: "\n", with: " ").prefix(140)
            logStep(pct, "CẢNH BÁO dump không có XML: \(preview)")
            return []
        }
    }

    private func tap(_ node: AirDroidUiNode, pct: Int, reason: String, using executor: (String) async throws -> String) async {
        let label = !node.text.isEmpty ? node.text : (!node.contentDesc.isEmpty ? node.contentDesc : node.resourceId.components(separatedBy: "/").last ?? "")
        let res = await runShell("input tap \(node.centerX) \(node.centerY)", using: executor)
        switch res {
        case .success:
            logStep(pct, "TAP (\(reason)): \"\(label)\" @(\(node.centerX),\(node.centerY)) [\(node.width)x\(node.height)]")
        case .failure(let err):
            logStep(pct, "LỖI TAP (\(reason)): \(err.localizedDescription)")
        }
    }

    private func clearAndType(_ node: AirDroidUiNode, value: String, isSecret: Bool, pct: Int, label: String, using executor: (String) async throws -> String) async {
        await tap(node, pct: pct, reason: "focus \(label)", using: executor)
        _ = await interruptibleSleep(0.24)
        _ = await runShell("input keyevent 123", using: executor)
        _ = await interruptibleSleep(0.08)
        let delRepeat = Array(repeating: "67", count: 28).joined(separator: " ")
        _ = await runShell("input keyevent \(delRepeat)", using: executor)
        _ = await interruptibleSleep(0.12)
        let escaped = escapeInputText(value)
        let res = await runShell("input text \(escaped)", using: executor)
        let shown = isSecret ? "*** (\(value.count) ký tự)" : value
        switch res {
        case .success:
            logStep(pct, "GÕ \(label): \(shown)")
        case .failure(let err):
            logStep(pct, "LỖI GÕ \(label): \(err.localizedDescription)")
        }
        _ = await interruptibleSleep(0.24)
    }

    private func findByTexts(_ nodes: [AirDroidUiNode], keywords: [String], requiredPkg: String? = nil) -> AirDroidUiNode? {
        let scoped = requiredPkg == nil ? nodes : nodes.filter { $0.pkg == requiredPkg }
        for kw in keywords {
            let lower = kw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if let exact = scoped.first(where: {
                $0.text.trimmingCharacters(in: .whitespacesAndNewlines).caseInsensitiveCompare(kw) == .orderedSame ||
                $0.contentDesc.trimmingCharacters(in: .whitespacesAndNewlines).caseInsensitiveCompare(kw) == .orderedSame
            }) {
                return exact
            }
            if lower.count > 3, let partial = scoped.first(where: { $0.labelLower.contains(lower) }) {
                return partial
            }
        }
        return nil
    }

    private func isPlayStore(_ nodes: [AirDroidUiNode]) -> Bool {
        let pkgs = Set(nodes.map(\.pkg).filter { !$0.isEmpty })
        return pkgs.contains("com.android.vending") && !pkgs.contains(Self.packageName)
    }

    private func screenDimensions(_ nodes: [AirDroidUiNode]) -> (Int, Int) {
        let w = max(320, nodes.map(\.right).max() ?? 1280)
        let h = max(240, nodes.map(\.bottom).max() ?? 720)
        return (w, h)
    }

    private func findUpdateCancel(_ nodes: [AirDroidUiNode]) -> AirDroidUiNode? {
        let blob = nodes.map(\.labelLower).joined(separator: " ")
        let isUpdate = blob.contains("update available") || blob.contains("new version") || blob.contains("bug fixes and finetunes") || blob.contains("update now")
        guard isUpdate else { return nil }
        return findByTexts(nodes, keywords: ["Cancel", "Later", "Not now", "Skip", "No thanks"])
    }

    private func isPromoAdPopup(_ nodes: [AirDroidUiNode]) -> Bool {
        let airNodes = nodes.filter { $0.pkg == Self.packageName }
        guard !airNodes.isEmpty else { return false }
        let blob = airNodes.map(\.labelLower).joined(separator: " ")
        let idBlob = airNodes.map { $0.resourceId.lowercased() }.joined(separator: " ")
        let adWords = ["buy now", "% off", "sale", "ends on", "discount", "promotion", "upgrade now", "special offer"]
        let adIds = ["iv_close", "btn_close", "img_close", "dialog_close", "promo", "banner", "ad_close", "close_btn"]
        return adWords.contains(where: { blob.contains($0) }) || (adIds.contains(where: { idBlob.contains($0) }) && airNodes.count <= 35)
    }

    private func findPromoAdClose(_ nodes: [AirDroidUiNode]) -> AirDroidUiNode? {
        let airNodes = nodes.filter { $0.pkg == Self.packageName }
        guard !airNodes.isEmpty else { return nil }
        let (sw, sh) = screenDimensions(nodes)
        if let txt = findByTexts(airNodes, keywords: ["×", "X", "Close", "Dismiss", "Skip"]), !txt.labelLower.contains("buy") {
            return txt
        }
        if let byId = airNodes.first(where: {
            let id = $0.resourceId.lowercased()
            return (id.contains("close") || id.contains("dismiss") || id.contains("iv_cancel")) &&
                $0.width >= 16 && $0.width <= sw / 3 && $0.height >= 16 && $0.height <= sh / 3
        }) {
            return byId
        }
        return airNodes.filter { n in
            let isIcon = n.className.lowercased().contains("image") || n.className.lowercased().contains("button") || n.clickable
            let isSquare = n.width >= 24 && n.width <= 140 && n.height >= 24 && n.height <= 140 && abs(n.width - n.height) <= 30
            let isCenter = abs(n.centerX - sw / 2) <= Int(Double(sw) * 0.18)
            let isLower = n.centerY >= Int(Double(sh) * 0.50) && n.centerY <= Int(Double(sh) * 0.90)
            return isIcon && isSquare && isCenter && isLower
        }.min(by: {
            (abs($0.centerX - sw / 2) + abs($0.centerY - Int(Double(sh) * 0.68))) <
            (abs($1.centerX - sw / 2) + abs($1.centerY - Int(Double(sh) * 0.68)))
        })
    }

    private func isStoragePermissionScreen(_ nodes: [AirDroidUiNode]) -> Bool {
        let blob = nodes.map(\.labelLower).joined(separator: " ")
        return (blob.contains("permission request") && blob.contains("storage")) ||
            blob.contains("please enable storage permission") ||
            blob.contains("save and manage files")
    }

    private func findStorageContinue(_ nodes: [AirDroidUiNode]) -> AirDroidUiNode? {
        guard isStoragePermissionScreen(nodes) else { return nil }
        return findByTexts(nodes, keywords: ["Continue", "Grant", "Allow"], requiredPkg: Self.packageName)
    }

    private func isEmailVerificationScreen(_ nodes: [AirDroidUiNode]) -> Bool {
        let blob = nodes.map(\.labelLower).joined(separator: " ")
        let keys = [
            "verification needed", "device verification", "validation purposes",
            "verify your email", "verification email", "check your email",
            "email verification", "confirm your email", "unusual login",
            "logging into a new device", "activate your account"
        ]
        return keys.contains(where: { blob.contains($0) })
    }

    private func findVerificationGotIt(_ nodes: [AirDroidUiNode]) -> AirDroidUiNode? {
        guard isEmailVerificationScreen(nodes) else { return nil }
        return findByTexts(nodes, keywords: ["Got it", "OK", "Close"])
    }

    private func findLoginSubmitButton(_ nodes: [AirDroidUiNode], editTexts: [AirDroidUiNode]) -> AirDroidUiNode? {
        let candidates = nodes.filter { n in
            n.pkg == Self.packageName &&
            !n.className.lowercased().contains("edittext") &&
            ["sign in", "log in"].contains(n.text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()) ||
            (n.pkg == Self.packageName && !n.className.lowercased().contains("edittext") &&
             ["sign in", "log in"].contains(n.contentDesc.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()))
        }
        guard !candidates.isEmpty else { return nil }
        if let lowestBottom = editTexts.map(\.bottom).max() {
            let below = candidates.filter { $0.top >= lowestBottom - 10 }
            if let best = below.max(by: { ($0.width * 10 + $0.centerY) < ($1.width * 10 + $1.centerY) }) {
                return best
            }
        }
        if let signUpY = nodes.first(where: { $0.pkg == Self.packageName && $0.text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "sign up" })?.centerY {
            let notTab = candidates.filter { abs($0.centerY - signUpY) > 40 }
            if let best = notTab.max(by: { ($0.width * 10 + $0.centerY) < ($1.width * 10 + $1.centerY) }) {
                return best
            }
        }
        return candidates.max(by: { ($0.width * 10 + $0.centerY) < ($1.width * 10 + $1.centerY) })
    }

    private func findSecurityIntroOk(_ nodes: [AirDroidUiNode]) -> AirDroidUiNode? {
        let blob = nodes.map(\.labelLower).joined(separator: " ")
        guard blob.contains("security & remote features") && (blob.contains("no, thanks") || blob.contains("choose which features")) else { return nil }
        return findByTexts(nodes, keywords: ["OK"], requiredPkg: Self.packageName)
    }

    private func findRemoteControlRow(_ nodes: [AirDroidUiNode]) -> AirDroidUiNode? {
        let blob = nodes.map(\.labelLower).joined(separator: " ")
        guard blob.contains("remote control"), !blob.contains("enable remote control") else { return nil }
        return nodes.first(where: { $0.pkg == Self.packageName && $0.text.trimmingCharacters(in: .whitespacesAndNewlines).caseInsensitiveCompare("Remote Control") == .orderedSame })
            ?? findByTexts(nodes, keywords: ["Remote Control"], requiredPkg: Self.packageName)
    }

    private func findEnableRemoteButton(_ nodes: [AirDroidUiNode]) -> AirDroidUiNode? {
        nodes.first(where: { $0.pkg == Self.packageName && $0.labelLower.contains("enable remote control") })
    }

    private func findStillEnableButton(_ nodes: [AirDroidUiNode]) -> AirDroidUiNode? {
        if let exact = nodes.first(where: {
            $0.pkg == Self.packageName && (
                $0.text.trimmingCharacters(in: .whitespacesAndNewlines).caseInsensitiveCompare("Still enable") == .orderedSame ||
                $0.contentDesc.trimmingCharacters(in: .whitespacesAndNewlines).caseInsensitiveCompare("Still enable") == .orderedSame
            )
        }) { return exact }
        if let contains = nodes.first(where: { $0.pkg == Self.packageName && $0.labelLower.contains("still enable") }) {
            return contains
        }
        if nodes.contains(where: { $0.labelLower.contains("attention") }) {
            return nodes.first(where: { $0.pkg == Self.packageName && $0.labelLower.contains("still") })
        }
        return nil
    }

    private func findKingRootAllow(_ nodes: [AirDroidUiNode]) -> AirDroidUiNode? {
        let hasPkg = nodes.contains(where: { $0.pkg.lowercased().contains("kingroot") || $0.pkg.lowercased().contains("kinguser") })
        let blob = nodes.map(\.labelLower).joined(separator: " ")
        let isRoot = hasPkg || blob.contains("kingroot") || blob.contains("root permission") || blob.contains("superuser") || blob.contains("root access")
        guard isRoot else { return nil }
        return findByTexts(nodes, keywords: ["Allow", "Permit", "Authorize", "Grant", "授权", "允许", "Cho phép"])
    }


    private func isCompleteActionChooser(_ nodes: [AirDroidUiNode]) -> Bool {
        let blob = nodes.map { $0.labelLower }.joined(separator: " ")
        let hasTitle = blob.contains("complete action using") ||
            blob.contains("hoàn tất thao tác") ||
            (blob.contains("just once") && blob.contains("always"))
        let hasOptions = blob.contains("battery optimization") ||
            blob.contains("tối ưu hóa pin") ||
            blob.contains("settings") ||
            blob.contains("cài đặt")
        return hasTitle && hasOptions
    }

    private func isBatteryOptScreen(_ nodes: [AirDroidUiNode]) -> Bool {
        let blob = nodes.map { $0.labelLower }.joined(separator: " ")
        return blob.contains("ignore battery") ||
            blob.contains("battery optimization") ||
            blob.contains("let app always run") ||
            blob.contains("don't optimize") ||
            blob.contains("unrestricted")
    }

    private func handleCompleteActionChooser(
        initialNodes: [AirDroidUiNode],
        pct: Int,
        using executor: (String) async throws -> String
    ) async -> [AirDroidUiNode] {
        var nodes = initialNodes
        logStep(pct, "Phát hiện hộp thoại 'Complete action using' (lần đầu cài app).")

        let batteryOpt = findByTexts(nodes, keywords: ["Battery optimization", "Tối ưu hóa pin"])
        let targetOption = batteryOpt ?? findByTexts(nodes, keywords: ["Settings", "Cài đặt"])
        if let option = targetOption {
            await tap(option, pct: pct, reason: "Chooser -> \(option.text.isEmpty ? "Battery optimization" : option.text)", using: executor)
            _ = await interruptibleSleep(0.7)
            nodes = await dumpUiNodes(pct: pct, using: executor)
        }

        let justOnce = findByTexts(nodes, keywords: ["JUST ONCE", "Just once", "Chỉ lần này"])
            ?? findByTexts(nodes, keywords: ["ALWAYS", "Always", "Mọi lúc"])
        if let btn = justOnce {
            await tap(btn, pct: pct, reason: "Chooser -> \(btn.text.isEmpty ? "JUST ONCE" : btn.text)", using: executor)
            _ = await interruptibleSleep(1.3)
            nodes = await dumpUiNodes(pct: pct, using: executor)
        }

        if isCompleteActionChooser(nodes) {
            logStep(pct, "Chooser vẫn hiển thị -> gửi phím BACK (4) để thoát hộp thoại.")
            _ = await runShell("input keyevent 4", using: executor)
            _ = await interruptibleSleep(1.1)
            nodes = await dumpUiNodes(pct: pct, using: executor)
        }

        if isBatteryOptScreen(nodes) && !nodes.contains(where: { $0.pkg == Self.packageName && $0.labelLower.contains("security & remote") }) {
            if let allowBtn = findByTexts(nodes, keywords: ["Allow", "Cho phép", "Don't optimize", "Không tối ưu hóa", "OK"]) {
                await tap(allowBtn, pct: pct, reason: "Battery optimization -> \(allowBtn.text.isEmpty ? "Allow" : allowBtn.text)", using: executor)
                _ = await interruptibleSleep(1.0)
                nodes = await dumpUiNodes(pct: pct, using: executor)
            }
            if !nodes.contains(where: { $0.pkg == Self.packageName }) {
                logStep(pct, "Đang ở ngoài AirDroid (Battery optimization) -> gửi BACK quay lại.")
                _ = await runShell("input keyevent 4", using: executor)
                _ = await interruptibleSleep(1.1)
                nodes = await ensureForeground(pct: pct, using: executor)
            }
        }
        return nodes
    }

    private func findSystemPermissionAllow(_ nodes: [AirDroidUiNode]) -> AirDroidUiNode? {
        if findUpdateCancel(nodes) != nil || isEmailVerificationScreen(nodes) { return nil }
        let sysPkgs: Set<String> = [
            "com.android.packageinstaller", "com.google.android.packageinstaller",
            "com.android.permissioncontroller", "com.google.android.permissioncontroller",
            "com.android.systemui", "android"
        ]
        let dialogNodes = nodes.filter { sysPkgs.contains($0.pkg) }
        guard let btn = findByTexts(dialogNodes, keywords: ["While using the app", "Allow", "Start now", "OK", "Continue", "Accept"]) else { return nil }
        return btn.className.lowercased().contains("edittext") ? nil : btn
    }

    private func ensureForeground(pct: Int, using executor: (String) async throws -> String) async -> [AirDroidUiNode] {
        var nodes = await dumpUiNodes(pct: pct, using: executor)
        if isPlayStore(nodes) {
            logStep(pct, "Phát hiện lỡ mở Google Play -> quay lại \(Self.packageName)!")
            _ = await runShell("am force-stop com.android.vending >/dev/null 2>&1; monkey -p \(Self.packageName) -c android.intent.category.LAUNCHER 1 >/dev/null 2>&1", using: executor)
            _ = await interruptibleSleep(2.5)
            nodes = await dumpUiNodes(pct: pct, using: executor)
        }
        return nodes
    }

    private func clearBlockingPopupsAndStorage(initialNodes: [AirDroidUiNode], pct: Int, using executor: (String) async throws -> String) async -> [AirDroidUiNode] {
        var nodes = initialNodes
        var updateCancelled = 0
        var adClosed = 0
        var storageHandled = 0
        var sysAllowed = 0

        for _ in 1...10 {
            if cancelRequested { break }
            if let cancelBtn = findUpdateCancel(nodes) {
                await tap(cancelBtn, pct: pct, reason: "Update available -> Cancel", using: executor)
                updateCancelled += 1
                _ = await interruptibleSleep(1.2)
                nodes = await ensureForeground(pct: pct, using: executor)
                continue
            }
            if isCompleteActionChooser(nodes) {
                nodes = await handleCompleteActionChooser(initialNodes: nodes, pct: pct, using: executor)
                continue
            }
            if isPromoAdPopup(nodes) {
                if let closeBtn = findPromoAdClose(nodes) {
                    await tap(closeBtn, pct: pct, reason: "Đóng quảng cáo (X)", using: executor)
                } else {
                    logStep(pct, "Không thấy text nút X quảng cáo -> gửi phím BACK (4)!")
                    _ = await runShell("input keyevent 4", using: executor)
                }
                _ = await interruptibleSleep(1.3)
                var after = await ensureForeground(pct: pct, using: executor)
                if isPromoAdPopup(after) {
                    _ = await runShell("input keyevent 4", using: executor)
                    _ = await interruptibleSleep(1.2)
                    after = await ensureForeground(pct: pct, using: executor)
                }
                if !isPromoAdPopup(after) {
                    adClosed += 1
                    logStep(pct, "OK: Đã xác minh đóng popup quảng cáo.")
                }
                nodes = after
                continue
            }
            if let storageContinue = findStorageContinue(nodes) {
                await tap(storageContinue, pct: pct, reason: "Permission Request (Storage) -> Continue", using: executor)
                storageHandled += 1
                _ = await interruptibleSleep(1.5)
                var after = await ensureForeground(pct: pct, using: executor)
                if let sys = findSystemPermissionAllow(after) {
                    await tap(sys, pct: pct, reason: "System Allow (Storage)", using: executor)
                    sysAllowed += 1
                    _ = await interruptibleSleep(1.2)
                    after = await ensureForeground(pct: pct, using: executor)
                }
                nodes = after
                continue
            }
            if let sys = findSystemPermissionAllow(nodes) {
                await tap(sys, pct: pct, reason: "System Allow", using: executor)
                sysAllowed += 1
                _ = await interruptibleSleep(1.2)
                nodes = await ensureForeground(pct: pct, using: executor)
                continue
            }
            if let kr = findKingRootAllow(nodes) {
                await tap(kr, pct: pct, reason: "KingRoot Allow sớm", using: executor)
                _ = await interruptibleSleep(1.2)
                nodes = await ensureForeground(pct: pct, using: executor)
                continue
            }
            break
        }

        var parts: [String] = []
        if updateCancelled > 0 { parts.append("Cancel Update (\(updateCancelled))") }
        if adClosed > 0 { parts.append("Đóng quảng cáo (\(adClosed))") }
        if sysAllowed > 0 { parts.append("System Allow (\(sysAllowed))") }
        updateStep("popups", .success, parts.isEmpty ? "Không có popup Update/quảng cáo" : parts.joined(separator: ", "))
        if storageHandled > 0 {
            updateStep("permission", .success, "Đã bấm Continue & xử lý quyền Storage")
        } else if sysAllowed > 0 {
            updateStep("permission", .success, "Đã bấm Allow quyền hệ thống (\(sysAllowed))")
        } else {
            updateStep("permission", .skipped, "Không hiện màn hình xin quyền Storage")
        }
        return nodes
    }

    private func dismissVerificationDialog(initialNodes: [AirDroidUiNode], pct: Int, using executor: (String) async throws -> String) async -> ([AirDroidUiNode], Bool) {
        var nodes = initialNodes
        for attempt in 1...5 {
            if cancelRequested { return (nodes, false) }
            if !isEmailVerificationScreen(nodes) { return (nodes, true) }
            let gotIt = findVerificationGotIt(nodes) ?? nodes.first(where: {
                $0.pkg == Self.packageName && (
                    $0.text.trimmingCharacters(in: .whitespacesAndNewlines).caseInsensitiveCompare("Got it") == .orderedSame ||
                    $0.labelLower.contains("got it") ||
                    $0.text.trimmingCharacters(in: .whitespacesAndNewlines).caseInsensitiveCompare("OK") == .orderedSame
                )
            })
            if let gotIt, attempt <= 2 {
                await tap(gotIt, pct: pct, reason: "Đóng Verification Needed (Got it #\(attempt))", using: executor)
            } else {
                logStep(pct, "Gửi phím BACK (4) để đóng Verification Needed (#\(attempt))…")
                _ = await runShell("input keyevent 4", using: executor)
            }
            _ = await interruptibleSleep(1.3)
            nodes = await ensureForeground(pct: pct, using: executor)
        }
        return (nodes, !isEmailVerificationScreen(nodes))
    }

    func startLogin(email: String, password: String, using executor: (String) async throws -> String, onComplete: (String?) -> Void) async {
        resetUI()
        showProgressPopup = true
        state = .running

        let cleanEmail = email.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanEmail.isEmpty, !password.isEmpty else {
            updateStep("check", .error, "Thiếu Email hoặc Mật khẩu")
            statusLabel = "Lỗi: thiếu Email hoặc Mật khẩu"
            state = .error
            return
        }

        // 1. Check package
        updateStep("check", .running, "Đang kiểm tra gói \(Self.packageName)…")
        statusLabel = "Bước 1: Kiểm tra gói AirDroid…"
        progress = 0.05
        let pkgCheck = (try? await executor("pm path \(Self.packageName)"))?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if pkgCheck.isEmpty {
            updateStep("check", .error, "Chưa cài \(Self.packageName) trên Box")
            statusLabel = "Lỗi: Chưa cài AirDroid trên Box"
            state = .error
            return
        }
        updateStep("check", .success, "Đã thấy \(Self.packageName)")
        logStep(5, "OK: Đã tìm thấy \(Self.packageName)")

        // Pre-grant standard permissions
        var preGranted = 0
        for perm in Self.standardPermissions {
            if let out = try? await executor("pm grant \(Self.packageName) \(perm) 2>&1"),
               out.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                preGranted += 1
            }
        }
        logStep(8, "Đã pm grant trước: OK \(preGranted)/\(Self.standardPermissions.count) quyền chuẩn.")

        // 2. Launch & wait
        updateStep("launch", .running, "Đang mở AirDroid và chờ tải giao diện…")
        statusLabel = "Bước 2: Đang mở AirDroid…"
        progress = 0.12
        _ = await runShell("monkey -p \(Self.packageName) -c android.intent.category.LAUNCHER 1 2>&1", using: executor)
        var nodes: [AirDroidUiNode] = []
        var loadedSec = 0
        for attempt in 1...11 {
            if cancelRequested { return }
            let skipped = await interruptibleSleep(2.0)
            loadedSec = attempt * 2
            progress = Double(12 + attempt) / 100.0
            statusLabel = "Bước 2: Chờ giao diện AirDroid (\(loadedSec)/22s)…"
            nodes = await dumpUiNodes(pct: 12 + attempt, using: executor)
            if skipped {
                logStep(12 + attempt, "Người dùng bấm Bỏ qua chờ — đọc màn hình ngay!")
                break
            }
            if isPlayStore(nodes) {
                nodes = await ensureForeground(pct: 12 + attempt, using: executor)
                continue
            }
            if hasVisibleContent(nodes) || isPromoAdPopup(nodes) {
                logStep(12 + attempt, "OK: Đã đọc được màn hình sau ~\(loadedSec)s.")
                break
            }
        }
        updateStep("launch", (hasVisibleContent(nodes) || isPromoAdPopup(nodes)) ? .success : .warning, "Đã tải giao diện sau ~\(loadedSec)s")

        // 3 & 4. Clear popups & storage
        updateStep("popups", .running, "Đang quét Update / quảng cáo…")
        updateStep("permission", .running, "Đang kiểm tra quyền Storage…")
        progress = 0.25
        statusLabel = "Bước 3-4: Xử lý popup & quyền Storage…"
        nodes = await clearBlockingPopupsAndStorage(initialNodes: nodes, pct: 26, using: executor)
        logStep(28, "Màn hình sau dọn popup: \(summarizeScreen(nodes))")

        if isEmailVerificationScreen(nodes) {
            updateStep("login", .success, "Đã gửi đăng nhập trước đó")
            updateStep("verify", .running, "Đang chờ bạn xác nhận Email…")
            state = .waitingEmailVerify
            progress = 0.52
            return
        }

        if findSecurityIntroOk(nodes) != nil || findRemoteControlRow(nodes) != nil || findEnableRemoteButton(nodes) != nil || findStillEnableButton(nodes) != nil {
            updateStep("login", .skipped, "Đã đăng nhập sẵn")
            updateStep("verify", .skipped, "Không cần xác nhận Email")
            await enablePermissionsAndRemote(using: executor, onComplete: onComplete)
            return
        }

        // 5. Login
        updateStep("login", .running, "Đang mở form Sign in…")
        var editTexts = nodes.filter { $0.pkg == Self.packageName && $0.className.lowercased().contains("edittext") }
        if editTexts.isEmpty {
            if let meTab = findByTexts(nodes, keywords: ["Me"], requiredPkg: Self.packageName) {
                statusLabel = "Bước 5: Bấm tab Me…"
                progress = 0.30
                await tap(meTab, pct: 30, reason: "Mở tab Me", using: executor)
                _ = await interruptibleSleep(1.8)
                nodes = await ensureForeground(pct: 30, using: executor)
                nodes = await clearBlockingPopupsAndStorage(initialNodes: nodes, pct: 31, using: executor)
                if let tapSign = findByTexts(nodes, keywords: ["Tap to sign in", "Click to sign in", "Sign in or sign up", "Sign in", "Log in"], requiredPkg: Self.packageName) {
                    await tap(tapSign, pct: 34, reason: "Tap to sign in", using: executor)
                    for _ in 1...4 {
                        _ = await interruptibleSleep(1.5)
                        nodes = await ensureForeground(pct: 35, using: executor)
                        nodes = await clearBlockingPopupsAndStorage(initialNodes: nodes, pct: 35, using: executor)
                        editTexts = nodes.filter { $0.pkg == Self.packageName && $0.className.lowercased().contains("edittext") }
                        if !editTexts.isEmpty { break }
                    }
                }
            } else if let entry = findByTexts(nodes, keywords: ["Tap to sign in", "Click to sign in", "Sign in with AirDroid", "Sign in", "Log in", "Get started"], requiredPkg: Self.packageName) {
                await tap(entry, pct: 32, reason: "Mở form đăng nhập", using: executor)
                for _ in 1...4 {
                    _ = await interruptibleSleep(1.5)
                    nodes = await ensureForeground(pct: 33, using: executor)
                    nodes = await clearBlockingPopupsAndStorage(initialNodes: nodes, pct: 34, using: executor)
                    editTexts = nodes.filter { $0.pkg == Self.packageName && $0.className.lowercased().contains("edittext") }
                    if !editTexts.isEmpty { break }
                }
            }
        }

        if !editTexts.isEmpty {
            let emailField = editTexts.first(where: { !$0.password && ($0.labelLower.contains("email") || $0.labelLower.contains("account") || $0.resourceId.lowercased().contains("email")) })
                ?? editTexts.first(where: { !$0.password }) ?? editTexts[0]
            let passField = editTexts.first(where: { $0.password || $0.labelLower.contains("password") || $0.resourceId.lowercased().contains("password") })
                ?? (editTexts.count > 1 ? editTexts[1] : nil)

            progress = 0.38
            statusLabel = "Bước 5: Đang điền Email…"
            await clearAndType(emailField, value: cleanEmail, isSecret: false, pct: 38, label: "Email", using: executor)
            if let passField {
                progress = 0.44
                statusLabel = "Bước 5: Đang điền Mật khẩu…"
                await clearAndType(passField, value: password, isSecret: true, pct: 44, label: "Password", using: executor)
            }
            _ = await runShell("input keyevent 111", using: executor)
            _ = await interruptibleSleep(0.7)
            nodes = await ensureForeground(pct: 48, using: executor)
            editTexts = nodes.filter { $0.pkg == Self.packageName && $0.className.lowercased().contains("edittext") }

            progress = 0.50
            statusLabel = "Bước 5: Bấm nút Sign in xanh lớn dưới…"
            if let submitBtn = findLoginSubmitButton(nodes, editTexts: editTexts) {
                await tap(submitBtn, pct: 50, reason: "Submit Sign in (nút xanh lớn dưới)", using: executor)
                updateStep("login", .success, "Đã điền & bấm Sign in dưới @(\(submitBtn.centerX),\(submitBtn.centerY))")
            } else {
                _ = await runShell("input keyevent 66", using: executor)
                updateStep("login", .warning, "Không thấy nút Sign in xanh -> gửi Enter")
            }

            for i in 1...5 {
                if cancelRequested { return }
                _ = await interruptibleSleep(1.8)
                nodes = await ensureForeground(pct: 50 + i, using: executor)
                if isEmailVerificationScreen(nodes) {
                    updateStep("verify", .running, "Hiện bảng Verification Needed — chờ xác nhận Email")
                    state = .waitingEmailVerify
                    progress = 0.52
                    statusLabel = "Tạm dừng: chờ xác nhận Email"
                    return
                }
                if findSecurityIntroOk(nodes) != nil || findRemoteControlRow(nodes) != nil || isStoragePermissionScreen(nodes) {
                    updateStep("verify", .skipped, "Không yêu cầu xác nhận Email")
                    break
                }
            }
        } else {
            updateStep("login", .skipped, "Không thấy form EditText (đã đăng nhập sẵn)")
            updateStep("verify", .skipped, "Không cần xác nhận Email")
        }

        if isEmailVerificationScreen(nodes) {
            updateStep("verify", .running, "Hiện bảng Verification Needed — chờ xác nhận Email")
            state = .waitingEmailVerify
            progress = 0.52
            return
        }

        await enablePermissionsAndRemote(using: executor, onComplete: onComplete)
    }

    func resumeAfterVerify(email: String, password: String, using executor: (String) async throws -> String, onComplete: (String?) -> Void) async {
        showProgressPopup = true
        state = .running
        cancelRequested = false
        updateStep("verify", .running, "Đang đóng Got it & xác minh màn hình…")
        statusLabel = "Bước 6: Đang đóng Got it…"
        progress = 0.55

        var nodes = await ensureForeground(pct: 55, using: executor)
        let (afterDismiss, closed) = await dismissVerificationDialog(initialNodes: nodes, pct: 56, using: executor)
        nodes = afterDismiss
        if !closed {
            updateStep("verify", .error, "Chưa đóng được bảng Got it — hãy bấm tay rồi bấm Tiếp tục")
            state = .waitingEmailVerify
            return
        }
        logStep(56, "OK: Đã đóng bảng Got it thành công.")

        if let cancelBtn = findUpdateCancel(nodes) {
            await tap(cancelBtn, pct: 57, reason: "Update available -> Cancel", using: executor)
            _ = await interruptibleSleep(1.1)
            nodes = await ensureForeground(pct: 57, using: executor)
        }

        var editTexts = nodes.filter { $0.pkg == Self.packageName && $0.className.lowercased().contains("edittext") }
        let emailEmpty = !editTexts.isEmpty && editTexts[0].text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        if emailEmpty && !email.isEmpty && !password.isEmpty {
            await clearAndType(editTexts[0], value: email.trimmingCharacters(in: .whitespacesAndNewlines), isSecret: false, pct: 57, label: "Email", using: executor)
            if editTexts.count > 1 {
                await clearAndType(editTexts[1], value: password, isSecret: true, pct: 58, label: "Password", using: executor)
            }
            _ = await runShell("input keyevent 111", using: executor)
            _ = await interruptibleSleep(0.6)
            nodes = await ensureForeground(pct: 58, using: executor)
            editTexts = nodes.filter { $0.pkg == Self.packageName && $0.className.lowercased().contains("edittext") }
        }

        statusLabel = "Bước 6: Bấm lại nút Sign in xanh dưới…"
        progress = 0.59
        if let submitAgain = findLoginSubmitButton(nodes, editTexts: editTexts) {
            await tap(submitAgain, pct: 59, reason: "Sign in lại sau xác nhận Email", using: executor)
        } else if !editTexts.isEmpty {
            _ = await runShell("input keyevent 66", using: executor)
        }

        var verified = false
        for waitIdx in 1...4 {
            if cancelRequested { return }
            _ = await interruptibleSleep(2.0)
            nodes = await ensureForeground(pct: 59 + waitIdx, using: executor)
            if isEmailVerificationScreen(nodes) {
                updateStep("verify", .warning, "Vẫn hiện Verification Needed — kiểm tra lại email")
                state = .waitingEmailVerify
                return
            }
            let stillOnLogin = nodes.contains(where: { $0.pkg == Self.packageName && $0.className.lowercased().contains("edittext") })
            if !stillOnLogin || findSecurityIntroOk(nodes) != nil || findRemoteControlRow(nodes) != nil || isStoragePermissionScreen(nodes) {
                verified = true
                break
            }
        }
        updateStep("verify", verified ? .success : .warning, verified ? "Đã đóng Got it & đăng nhập lại thành công" : "Đã bấm Sign in lại (đang chờ chuyển màn)")
        await enablePermissionsAndRemote(using: executor, onComplete: onComplete)
    }

    private func enablePermissionsAndRemote(using executor: (String) async throws -> String, onComplete: (String?) -> Void) async {
        var tappedSecurityOk = false
        var tappedRemoteRow = false
        var tappedEnableBtn = false
        var tappedStillEnable = false
        var kingRootTapped = 0
        var openedMeOnce = false

        for step in 1...26 {
            if cancelRequested { return }
            let pct = min(84, 62 + step)
            var nodes = await ensureForeground(pct: pct, using: executor)

            if let cancelBtn = findUpdateCancel(nodes) {
                await tap(cancelBtn, pct: pct, reason: "Update available -> Cancel", using: executor)
                _ = await interruptibleSleep(1.2)
                continue
            }
            if isCompleteActionChooser(nodes) {
                updateStep("sec_intro", .running, "Đang xử lý Complete action using…")
                statusLabel = "Xử lý Complete action using (Battery optimization)…"
                nodes = await handleCompleteActionChooser(initialNodes: nodes, pct: pct, using: executor)
                continue
            }
            if isPromoAdPopup(nodes) || findStorageContinue(nodes) != nil {
                nodes = await clearBlockingPopupsAndStorage(initialNodes: nodes, pct: pct, using: executor)
                continue
            }
            if let kr = findKingRootAllow(nodes) {
                await tap(kr, pct: pct, reason: "KingRoot Allow", using: executor)
                kingRootTapped += 1
                _ = await interruptibleSleep(1.3)
                continue
            }
            if let stillBtn = findStillEnableButton(nodes) {
                updateStep("still_kr", .running, "Đang bấm Still enable…")
                progress = 0.91
                await tap(stillBtn, pct: 91, reason: "Attention -> Still enable", using: executor)
                _ = await interruptibleSleep(1.4)
                let after = await ensureForeground(pct: 92, using: executor)
                if findStillEnableButton(after) == nil { tappedStillEnable = true }
                break
            }
            if let enableBtn = findEnableRemoteButton(nodes), !tappedEnableBtn {
                updateStep("enable_wait", .running, "Đang bấm Enable remote control & chờ 10s…")
                progress = 0.74
                await tap(enableBtn, pct: 74, reason: "Enable remote control", using: executor)
                tappedEnableBtn = true

                for sec in stride(from: 10, through: 1, by: -1) {
                    if cancelRequested { return }
                    let pFloat = 0.75 + Double(10 - sec) * 0.014
                    let pInt = Int(pFloat * 100)
                    progress = pFloat
                    statusLabel = "Bước 9: Đếm ngược bật Remote (\(sec)s)…"
                    updateStep("enable_wait", .running, "Đang đếm ngược chờ bật Remote: còn \(sec)s…")
                    if sec % 2 == 0 {
                        let watch = await dumpUiNodes(pct: pInt, using: executor)
                        if let krW = findKingRootAllow(watch) {
                            await tap(krW, pct: pInt, reason: "KingRoot Allow (trong 10s)", using: executor)
                            kingRootTapped += 1
                        }
                    }
                    if await interruptibleSleep(1.0) {
                        logStep(pInt, "Người dùng bấm Bỏ qua chờ -> chuyển sang Still enable ngay!")
                        break
                    }
                }
                updateStep("enable_wait", .success, "Đã bấm Enable & hoàn tất chờ")

                updateStep("still_kr", .running, "Đang tìm nút Still enable…")
                for retry in 1...7 {
                    if cancelRequested { return }
                    progress = 0.91
                    statusLabel = "Bước 10: Tìm nút Still enable (\(retry)/7)…"
                    let afterNodes = await ensureForeground(pct: 91, using: executor)
                    if let krAfter = findKingRootAllow(afterNodes) {
                        await tap(krAfter, pct: 91, reason: "KingRoot Allow (sau 10s)", using: executor)
                        kingRootTapped += 1
                    }
                    if let still = findStillEnableButton(afterNodes) {
                        await tap(still, pct: 92, reason: "Attention -> Still enable", using: executor)
                        _ = await interruptibleSleep(1.4)
                        let verify = await ensureForeground(pct: 92, using: executor)
                        if findStillEnableButton(verify) == nil {
                            tappedStillEnable = true
                            break
                        }
                    }
                    _ = await interruptibleSleep(1.2)
                }
                break
            }
            if let remoteRow = findRemoteControlRow(nodes), !tappedRemoteRow {
                updateStep("remote_row", .running, "Đang bấm dòng Remote Control…")
                progress = 0.71
                await tap(remoteRow, pct: 71, reason: "Chọn dòng Remote Control", using: executor)
                _ = await interruptibleSleep(1.6)
                let afterRow = await ensureForeground(pct: 71, using: executor)
                if findEnableRemoteButton(afterRow) != nil || findRemoteControlRow(afterRow) == nil {
                    tappedRemoteRow = true
                    updateStep("remote_row", .success, "Đã vào màn Remote Control")
                }
                continue
            }
            if let secOk = findSecurityIntroOk(nodes), !tappedSecurityOk {
                updateStep("sec_intro", .running, "Đang bấm OK…")
                progress = 0.68
                await tap(secOk, pct: 68, reason: "Security & Remote Features -> OK", using: executor)
                _ = await interruptibleSleep(1.6)
                let afterOk = await ensureForeground(pct: 68, using: executor)
                if findSecurityIntroOk(afterOk) == nil {
                    tappedSecurityOk = true
                    updateStep("sec_intro", .success, "Đã bấm OK & sang danh sách")
                }
                continue
            }
            if let sys = findSystemPermissionAllow(nodes) {
                await tap(sys, pct: pct, reason: "System Allow", using: executor)
                _ = await interruptibleSleep(1.2)
                continue
            }
            if let secMenu = findByTexts(nodes, keywords: ["Security & Remote Features", "Security & Remote"], requiredPkg: Self.packageName) {
                await tap(secMenu, pct: pct, reason: "Mở Security & Remote Features", using: executor)
                _ = await interruptibleSleep(1.4)
                continue
            }
            if !openedMeOnce, let meTab = findByTexts(nodes, keywords: ["Me"], requiredPkg: Self.packageName) {
                await tap(meTab, pct: pct, reason: "Mở tab Me", using: executor)
                openedMeOnce = true
                _ = await interruptibleSleep(1.4)
                continue
            }
            logStep(pct, "Đang đọc màn hình (\(step)/26): \(summarizeScreen(nodes))")
            if await interruptibleSleep(1.3) {
                logStep(pct, "Người dùng bấm Tiếp tục — quét lại màn hình ngay!")
            }
        }

        if !tappedSecurityOk { updateStep("sec_intro", .skipped, "Không hiện màn giới thiệu") }
        if !tappedRemoteRow { updateStep("remote_row", .warning, "Chưa thấy dòng Remote Control") }
        if !tappedEnableBtn { updateStep("enable_wait", .warning, "Chưa thấy nút Enable remote control") }

        for i in 1...8 {
            if cancelRequested { return }
            let pctInt = 93 + (i * 6 / 8)
            progress = Double(pctInt) / 100.0
            statusLabel = "Bước 10: Canh popup KingRoot (\(i)/8)…"
            if await interruptibleSleep(1.6) {
                logStep(pctInt, "Người dùng bấm Tiếp tục -> Bỏ qua canh KingRoot còn lại, về Home!")
                break
            }
            let watch = await dumpUiNodes(pct: pctInt, using: executor)
            if let kr = findKingRootAllow(watch) {
                await tap(kr, pct: pctInt, reason: "KingRoot Allow #\(i)", using: executor)
                kingRootTapped += 1
            } else if let sys = findSystemPermissionAllow(watch) {
                await tap(sys, pct: pctInt, reason: "System Allow #\(i)", using: executor)
            }
        }

        // Bấm HOME (keyevent 3) quay về màn hình chính
        _ = await runShell("input keyevent 3", using: executor)
        let macOut = (try? await executor("cat /sys/class/net/eth0/address /sys/class/net/wlan0/address 2>/dev/null")) ?? ""
        let macRegex = try? NSRegularExpression(pattern: "^([0-9A-F]{2}:){5}[0-9A-F]{2}$")
        let detectedMac = macOut
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() }
            .first(where: { line in
                guard line != "00:00:00:00:00:00", let r = macRegex else { return false }
                let ns = line as NSString
                return r.firstMatch(in: line, range: NSRange(location: 0, length: ns.length)) != nil
            })

        let krText: String
        if tappedStillEnable && kingRootTapped > 0 {
            krText = "Still enable + KingRoot Allow (\(kingRootTapped) lần) • Đã về Home"
        } else if tappedStillEnable {
            krText = "Still enable OK (không thấy KingRoot) • Đã về Home"
        } else if kingRootTapped > 0 {
            krText = "KingRoot Allow (\(kingRootTapped) lần) • Đã về Home"
        } else {
            krText = "Đã về màn hình chính (Home)"
        }
        updateStep("still_kr", (tappedStillEnable || kingRootTapped > 0) ? .success : .warning, krText)
        progress = 1.0
        statusLabel = "Hoàn tất thiết lập AirDroid Remote & đã về Home!"
        state = .done
        logStep(100, "HOÀN TẤT: \(krText)")
        onComplete(detectedMac)
    }
}
