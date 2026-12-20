package com.dts.androidbox.service

import android.util.Xml
import kotlinx.coroutines.delay
import org.xmlpull.v1.XmlPullParser
import java.io.StringReader
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale

enum class AirDroidFlowState {
    IDLE,
    RUNNING,
    WAITING_EMAIL_VERIFY,
    DONE,
    ERROR
}

enum class StepStatus {
    PENDING,
    RUNNING,
    SUCCESS,
    SKIPPED,
    WARNING,
    ERROR
}

data class AirDroidStepReport(
    val id: String,
    val title: String,
    val status: StepStatus = StepStatus.PENDING,
    val detail: String = ""
)

data class UiNodeInfo(
    val text: String,
    val contentDesc: String,
    val resourceId: String,
    val className: String,
    val pkg: String,
    val clickable: Boolean,
    val password: Boolean,
    val left: Int,
    val top: Int,
    val right: Int,
    val bottom: Int
) {
    val centerX: Int get() = (left + right) / 2
    val centerY: Int get() = (top + bottom) / 2
    val width: Int get() = (right - left).coerceAtLeast(0)
    val height: Int get() = (bottom - top).coerceAtLeast(0)
    val labelLower: String
        get() = "$text $contentDesc".trim().lowercase()
}

/**
 * Tự động hoá AirDroid (com.sand.airdroid) theo thời gian thực bằng state machine "Đọc màn hình -> Thao tác -> Xác minh thành công -> Bước tiếp theo".
 * Bản v2.10:
 * - Chờ lần mở đầu tiên kỹ hơn (poll tối đa 22s đến khi giao diện sẵn sàng).
 * - Đóng được cả popup "Update available" (Cancel) VÀ popup quảng cáo sau update (Sale / Buy Now -> nút X tròn bên dưới hoặc BACK, xác minh đã biến mất).
 * - Xử lý màn hình "Permission Request" (Storage permission -> bấm Continue -> xử lý Allow hệ thống nếu hiện -> xác minh đã qua màn hình).
 * - Nút "Sign in": chỉ bấm nút xanh lớn BÊN DƯỚI ô Password (loại trừ tab "Sign in" trên cùng cạnh "Sign up").
 * - "Verification Needed" ("Got it") -> tạm dừng chờ người dùng xác nhận email -> bấm Tiếp tục -> đóng Got it -> bấm lại Sign in lớn bên dưới.
 * - "Security & Remote Features" -> bấm OK -> chọn dòng Remote Control -> bấm Enable remote control -> đếm ngược 10s -> bấm "Still enable" -> canh KingRoot Allow.
 * - Báo cáo tiến trình từng bước (AirDroidStepReport) theo thời gian thực để hiện trong popup APK.
 */
class AirDroidAutomator(
    private val runShell: suspend (String) -> Result<String>
) {
    companion object {
        const val PACKAGE_NAME = "com.sand.airdroid"
        private const val DUMP_PATH = "/sdcard/dts_airdroid_ui.xml"
        private val BOUNDS_REGEX = Regex("""\[(\d+),(\d+)\]\[(\d+),(\d+)\]""")

        private val STANDARD_PERMISSIONS = listOf(
            "android.permission.CAMERA",
            "android.permission.RECORD_AUDIO",
            "android.permission.READ_EXTERNAL_STORAGE",
            "android.permission.WRITE_EXTERNAL_STORAGE",
            "android.permission.ACCESS_FINE_LOCATION",
            "android.permission.ACCESS_COARSE_LOCATION",
            "android.permission.POST_NOTIFICATIONS"
        )

        fun defaultSteps(): List<AirDroidStepReport> = listOf(
            AirDroidStepReport("check", "1. Kiểm tra gói AirDroid"),
            AirDroidStepReport("launch", "2. Mở app & chờ tải giao diện"),
            AirDroidStepReport("popups", "3. Đóng Update (Cancel) & quảng cáo (X)"),
            AirDroidStepReport("permission", "4. Cấp quyền Storage (Continue / Allow)"),
            AirDroidStepReport("login", "5. Vào Me & bấm nút Sign in xanh dưới"),
            AirDroidStepReport("verify", "6. Xác nhận Email & Sign in lại"),
            AirDroidStepReport("sec_intro", "7. Security & Remote Features (OK)"),
            AirDroidStepReport("remote_row", "8. Chọn dòng Remote Control"),
            AirDroidStepReport("enable_wait", "9. Enable remote control & chờ 10s"),
            AirDroidStepReport("still_kr", "10. Still enable, KingRoot & về Home")
        )
    }

    private val timeFmt = SimpleDateFormat("HH:mm:ss", Locale.getDefault())
    @Volatile private var skipWaitRequested = false

    /** Cho phép người dùng bấm "Bỏ qua chờ -> Bước tiếp" khi thấy màn hình trên Box đã sẵn sàng. */
    fun requestSkipWait() {
        skipWaitRequested = true
    }

    private fun consumeSkipWait(): Boolean {
        if (skipWaitRequested) {
            skipWaitRequested = false
            return true
        }
        return false
    }

    private suspend fun interruptibleDelay(totalMs: Long): Boolean {
        var elapsed = 0L
        while (elapsed < totalMs) {
            if (consumeSkipWait()) return true
            val step = (totalMs - elapsed).coerceAtMost(100L)
            delay(step)
            elapsed += step
        }
        return consumeSkipWait()
    }
    private val steps = defaultSteps().toMutableList()
    private var stepListener: ((List<AirDroidStepReport>) -> Unit)? = null

    private fun resetSteps() {
        steps.clear()
        steps.addAll(defaultSteps())
        stepListener?.invoke(steps.toList())
    }

    private fun updateStep(id: String, status: StepStatus, detail: String = "") {
        val idx = steps.indexOfFirst { it.id == id }
        if (idx >= 0) {
            steps[idx] = steps[idx].copy(status = status, detail = detail)
            stepListener?.invoke(steps.toList())
        }
    }

    private fun logStep(pct: Int, msg: String, onLog: (String) -> Unit) {
        onLog("[${timeFmt.format(Date())}] [${pct}%] $msg")
    }

    private fun summarizeVisibleScreen(nodes: List<UiNodeInfo>): String {
        val texts = nodes.mapNotNull { n ->
            n.text.trim().takeIf { it.isNotEmpty() }
                ?: n.contentDesc.trim().takeIf { it.isNotEmpty() }
        }.distinct().take(12)
        val pkgs = nodes.map { it.pkg }.filter { it.isNotBlank() }.distinct().take(3)
        return "pkg=${pkgs.joinToString(",")} | nodes=${nodes.size} | visible=[${texts.joinToString(" / ")}]"
    }

    private fun hasVisibleContent(nodes: List<UiNodeInfo>): Boolean {
        if (nodes.any { it.className.contains("EditText", ignoreCase = true) }) return true
        return nodes.any { it.text.trim().isNotEmpty() || it.contentDesc.trim().isNotEmpty() }
    }

    private fun escapeInputText(raw: String): String {
        val sb = StringBuilder()
        for (ch in raw) {
            when (ch) {
                ' ' -> sb.append("%s")
                '\\', '"', '\'', '`', '$', '&', '|', ';', '<', '>', '(', ')', '{', '}', '[', ']', '*', '?', '!', '~', '#' -> {
                    sb.append('\\').append(ch)
                }
                else -> sb.append(ch)
            }
        }
        return sb.toString()
    }

    private suspend fun dumpUiNodes(pct: Int, onLog: (String) -> Unit): List<UiNodeInfo> {
        val res = runShell("uiautomator dump $DUMP_PATH 2>&1 && cat $DUMP_PATH")
        if (res.isFailure) {
            logStep(pct, "LỖI uiautomator dump: ${res.exceptionOrNull()?.message}", onLog)
            return emptyList()
        }
        val out = res.getOrDefault("")
        val xmlStart = out.indexOf("<?xml")
        val hierarchyStart = out.indexOf("<hierarchy")
        val start = when {
            xmlStart >= 0 -> xmlStart
            hierarchyStart >= 0 -> hierarchyStart
            else -> {
                val preview = out.trim().replace("\n", " ").take(140)
                logStep(pct, "CẢNH BÁO dump không có XML: $preview", onLog)
                return emptyList()
            }
        }
        return parseUiXml(out.substring(start))
    }

    private fun parseUiXml(xml: String): List<UiNodeInfo> {
        val list = mutableListOf<UiNodeInfo>()
        runCatching {
            val parser = Xml.newPullParser()
            parser.setInput(StringReader(xml))
            var event = parser.eventType
            while (event != XmlPullParser.END_DOCUMENT) {
                if (event == XmlPullParser.START_TAG && parser.name == "node") {
                    val bounds = parser.getAttributeValue(null, "bounds").orEmpty()
                    val m = BOUNDS_REGEX.find(bounds)
                    if (m != null) {
                        val x1 = m.groupValues[1].toIntOrNull() ?: 0
                        val y1 = m.groupValues[2].toIntOrNull() ?: 0
                        val x2 = m.groupValues[3].toIntOrNull() ?: 0
                        val y2 = m.groupValues[4].toIntOrNull() ?: 0
                        if (x2 > x1 && y2 > y1) {
                            list.add(
                                UiNodeInfo(
                                    text = parser.getAttributeValue(null, "text").orEmpty(),
                                    contentDesc = parser.getAttributeValue(null, "content-desc").orEmpty(),
                                    resourceId = parser.getAttributeValue(null, "resource-id").orEmpty(),
                                    className = parser.getAttributeValue(null, "class").orEmpty(),
                                    pkg = parser.getAttributeValue(null, "package").orEmpty(),
                                    clickable = parser.getAttributeValue(null, "clickable") == "true",
                                    password = parser.getAttributeValue(null, "password") == "true",
                                    left = x1,
                                    top = y1,
                                    right = x2,
                                    bottom = y2
                                )
                            )
                        }
                    }
                }
                event = parser.next()
            }
        }
        return list
    }

    private suspend fun tap(node: UiNodeInfo, pct: Int, reason: String, onLog: (String) -> Unit) {
        val label = node.text.ifBlank { node.contentDesc.ifBlank { node.resourceId.substringAfterLast("/") } }
        val r = runShell("input tap ${node.centerX} ${node.centerY}")
        if (r.isSuccess) {
            logStep(pct, "TAP ($reason): \"$label\" @(${node.centerX},${node.centerY}) [${node.width}x${node.height}]", onLog)
        } else {
            logStep(pct, "LỖI TAP ($reason): ${r.exceptionOrNull()?.message}", onLog)
        }
    }

    private suspend fun clearAndType(node: UiNodeInfo, value: String, isSecret: Boolean, pct: Int, label: String, onLog: (String) -> Unit) {
        tap(node, pct, "focus $label", onLog)
        delay(240)
        runShell("input keyevent 123")
        delay(80)
        val delRepeat = (1..28).joinToString(" ") { "67" }
        runShell("input keyevent $delRepeat")
        delay(120)
        val escaped = escapeInputText(value)
        val typeRes = runShell("input text $escaped")
        val shown = if (isSecret) "*** (${value.length} ký tự)" else value
        if (typeRes.isSuccess) {
            logStep(pct, "GÕ $label: $shown", onLog)
        } else {
            logStep(pct, "LỖI GÕ $label: ${typeRes.exceptionOrNull()?.message}", onLog)
        }
        delay(240)
    }

    private fun findByTexts(
        nodes: List<UiNodeInfo>,
        vararg keywords: String,
        requiredPkg: String? = null
    ): UiNodeInfo? {
        val scoped = if (requiredPkg != null) nodes.filter { it.pkg == requiredPkg } else nodes
        for (kw in keywords) {
            val lower = kw.trim().lowercase()
            scoped.firstOrNull {
                it.text.trim().equals(kw, ignoreCase = true) ||
                    it.contentDesc.trim().equals(kw, ignoreCase = true)
            }?.let { return it }
            if (lower.length > 3) {
                scoped.firstOrNull { it.labelLower.contains(lower) }?.let { return it }
            }
        }
        return null
    }

    private fun isPlayStore(nodes: List<UiNodeInfo>): Boolean {
        val mainPkgs = nodes.map { it.pkg }.filter { it.isNotBlank() }.toSet()
        return mainPkgs.isNotEmpty() && mainPkgs.contains("com.android.vending") && !mainPkgs.contains(PACKAGE_NAME)
    }

    private fun screenDimensions(nodes: List<UiNodeInfo>): Pair<Int, Int> {
        val maxW = nodes.maxOfOrNull { it.right } ?: 1280
        val maxH = nodes.maxOfOrNull { it.bottom } ?: 720
        return Pair(maxW.coerceAtLeast(320), maxH.coerceAtLeast(240))
    }

    /** Popup "Update available" (Cancel | OK) — luôn chọn Cancel */
    private fun findUpdateCancelButton(nodes: List<UiNodeInfo>): UiNodeInfo? {
        val blob = nodes.joinToString(" ") { it.labelLower }
        val isUpdatePopup = blob.contains("update available") ||
            blob.contains("new version") ||
            blob.contains("bug fixes and finetunes") ||
            blob.contains("update now")
        if (!isUpdatePopup) return null
        return findByTexts(nodes, "Cancel", "Later", "Not now", "Skip", "No thanks")
    }

    /**
     * Phát hiện popup quảng cáo khuyến mãi sau bảng Update (vd: Christmas & New Year Sale, UP TO 50% OFF, Buy Now, Ends on...).
     * Lưu ý: TUYỆT ĐỐI KHÔNG bấm "Buy Now"!
     */
    private fun isPromoAdPopup(nodes: List<UiNodeInfo>): Boolean {
        val airNodes = nodes.filter { it.pkg == PACKAGE_NAME }
        if (airNodes.isEmpty()) return false
        val blob = airNodes.joinToString(" ") { it.labelLower }
        val idBlob = airNodes.joinToString(" ") { it.resourceId.lowercase() }
        val hasAdText = listOf("buy now", "% off", "sale", "ends on", "discount", "promotion", "upgrade now", "special offer")
            .any { blob.contains(it) }
        val hasAdId = listOf("iv_close", "btn_close", "img_close", "dialog_close", "promo", "banner", "ad_close", "close_btn")
            .any { idBlob.contains(it) }
        // Hoặc popup overlay có rất ít node text đè lên màn hình chính (Transfer/Tools/Me không thấy rõ, hoặc chỉ có 1 ảnh + nút X nhỏ)
        val hasOverlayClose = hasAdId && airNodes.size <= 35
        return hasAdText || hasOverlayClose
    }

    private fun findPromoAdCloseButton(nodes: List<UiNodeInfo>): UiNodeInfo? {
        val airNodes = nodes.filter { it.pkg == PACKAGE_NAME }
        if (airNodes.isEmpty()) return null
        val (sw, sh) = screenDimensions(nodes)

        // 1. Khớp theo text/contentDesc nút đóng
        findByTexts(airNodes, "×", "X", "Close", "Dismiss", "Skip")?.let {
            if (!it.labelLower.contains("buy")) return it
        }

        // 2. Khớp theo resourceId chứa close / dismiss / cancel
        val byId = airNodes.firstOrNull { n ->
            val id = n.resourceId.lowercase()
            (id.contains("close") || id.contains("dismiss") || id.contains("iv_cancel")) &&
                n.width in 16..(sw / 3) &&
                n.height in 16..(sh / 3)
        }
        if (byId != null) return byId

        // 3. Khớp hình học nút X tròn nhỏ nằm ở giữa phía dưới banner quảng cáo (như ảnh Sale 50% OFF)
        return airNodes
            .filter { n ->
                val isIcon = n.className.contains("Image", ignoreCase = true) ||
                    n.className.contains("Button", ignoreCase = true) ||
                    n.clickable
                val isSmallSquare = n.width in 24..140 && n.height in 24..140 &&
                    kotlin.math.abs(n.width - n.height) <= 30
                val isCenteredX = kotlin.math.abs(n.centerX - sw / 2) <= sw * 0.18
                val isLowerHalf = n.centerY in (sh * 0.50).toInt()..(sh * 0.90).toInt()
                isIcon && isSmallSquare && isCenteredX && isLowerHalf
            }
            .minByOrNull { kotlin.math.abs(it.centerX - sw / 2) + kotlin.math.abs(it.centerY - (sh * 0.68).toInt()) }
    }

    /** Màn hình "Permission Request" yêu cầu quyền Storage (có nút "Continue" và "Skip") */
    private fun isStoragePermissionScreen(nodes: List<UiNodeInfo>): Boolean {
        val blob = nodes.joinToString(" ") { it.labelLower }
        return (blob.contains("permission request") && blob.contains("storage")) ||
            blob.contains("please enable storage permission") ||
            blob.contains("save and manage files")
    }

    private fun findStorageContinueButton(nodes: List<UiNodeInfo>): UiNodeInfo? {
        if (!isStoragePermissionScreen(nodes)) return null
        return findByTexts(nodes, "Continue", "Grant", "Allow", requiredPkg = PACKAGE_NAME)
    }

    /** Popup "Verification Needed" / "Got it" */
    private fun isEmailVerificationScreen(nodes: List<UiNodeInfo>): Boolean {
        val blob = nodes.joinToString(" ") { it.labelLower }
        return listOf(
            "verification needed",
            "device verification",
            "validation purposes",
            "verify your email",
            "verification email",
            "check your email",
            "email verification",
            "confirm your email",
            "unusual login",
            "logging into a new device",
            "activate your account"
        ).any { blob.contains(it) }
    }

    private fun findVerificationGotIt(nodes: List<UiNodeInfo>): UiNodeInfo? {
        if (!isEmailVerificationScreen(nodes)) return null
        return findByTexts(nodes, "Got it", "OK", "Close")
    }

    /**
     * Chỉ chọn nút submit "Sign in" MÀU XANH LỚN ở DƯỚI form (loại trừ tab "Sign in" trên cùng cạnh "Sign up").
     */
    private fun findLoginSubmitButton(nodes: List<UiNodeInfo>, editTexts: List<UiNodeInfo>): UiNodeInfo? {
        val candidates = nodes.filter {
            it.pkg == PACKAGE_NAME &&
                !it.className.contains("EditText", ignoreCase = true) &&
                (it.text.trim().equals("Sign in", ignoreCase = true) ||
                    it.text.trim().equals("Log in", ignoreCase = true) ||
                    it.contentDesc.trim().equals("Sign in", ignoreCase = true) ||
                    it.contentDesc.trim().equals("Log in", ignoreCase = true))
        }
        if (candidates.isEmpty()) return null

        val lowestInputBottom = editTexts.maxOfOrNull { it.bottom }
        val signUpTabY = nodes.firstOrNull {
            it.pkg == PACKAGE_NAME && it.text.trim().equals("Sign up", ignoreCase = true)
        }?.centerY

        val belowInputs = if (lowestInputBottom != null) {
            candidates.filter { it.top >= lowestInputBottom - 10 }
        } else {
            emptyList()
        }
        if (belowInputs.isNotEmpty()) {
            return belowInputs.maxByOrNull { it.width * 10L + it.centerY }
        }

        val notTopTab = if (signUpTabY != null) {
            candidates.filter { kotlin.math.abs(it.centerY - signUpTabY) > 40 }
        } else {
            candidates
        }
        if (notTopTab.isNotEmpty()) {
            return notTopTab.maxByOrNull { it.width * 10L + it.centerY }
        }

        return candidates.maxByOrNull { it.width * 10L + it.centerY }
    }

    private fun findSecurityIntroOk(nodes: List<UiNodeInfo>): UiNodeInfo? {
        val blob = nodes.joinToString(" ") { it.labelLower }
        val isIntro = blob.contains("security & remote features") &&
            (blob.contains("no, thanks") || blob.contains("choose which features"))
        if (!isIntro) return null
        return findByTexts(nodes, "OK", requiredPkg = PACKAGE_NAME)
    }

    private fun findRemoteControlRow(nodes: List<UiNodeInfo>): UiNodeInfo? {
        val blob = nodes.joinToString(" ") { it.labelLower }
        if (!blob.contains("remote control")) return null
        if (blob.contains("enable remote control")) return null
        return nodes.firstOrNull {
            it.pkg == PACKAGE_NAME && it.text.trim().equals("Remote Control", ignoreCase = true)
        } ?: findByTexts(nodes, "Remote Control", requiredPkg = PACKAGE_NAME)
    }

    private fun findEnableRemoteButton(nodes: List<UiNodeInfo>): UiNodeInfo? {
        return nodes.firstOrNull {
            it.pkg == PACKAGE_NAME && it.labelLower.contains("enable remote control")
        }
    }

    private fun findStillEnableButton(nodes: List<UiNodeInfo>): UiNodeInfo? {
        return nodes.firstOrNull {
            it.pkg == PACKAGE_NAME &&
                (it.text.trim().equals("Still enable", ignoreCase = true) ||
                    it.contentDesc.trim().equals("Still enable", ignoreCase = true))
        } ?: nodes.firstOrNull {
            it.pkg == PACKAGE_NAME && it.labelLower.contains("still enable")
        } ?: nodes.firstOrNull {
            it.pkg == PACKAGE_NAME &&
                it.labelLower.contains("still") &&
                nodes.any { n -> n.labelLower.contains("attention") }
        }
    }

    private fun findKingRootAllow(nodes: List<UiNodeInfo>): UiNodeInfo? {
        val hasKingRootPkg = nodes.any {
            it.pkg.contains("kingroot", ignoreCase = true) || it.pkg.contains("kinguser", ignoreCase = true)
        }
        val blob = nodes.joinToString(" ") { it.labelLower }
        val looksLikeRootDialog = hasKingRootPkg ||
            blob.contains("kingroot") ||
            blob.contains("root permission") ||
            blob.contains("superuser") ||
            blob.contains("root access")
        if (!looksLikeRootDialog) return null
        return findByTexts(nodes, "Allow", "Permit", "Authorize", "Grant", "授权", "允许", "Cho phép")
    }


    private fun isCompleteActionChooser(nodes: List<UiNodeInfo>): Boolean {
        val blob = nodes.joinToString(" ") { it.labelLower }
        val hasTitle = blob.contains("complete action using") ||
            blob.contains("hoàn tất thao tác") ||
            (blob.contains("just once") && blob.contains("always"))
        val hasOptions = blob.contains("battery optimization") ||
            blob.contains("tối ưu hóa pin") ||
            blob.contains("settings") ||
            blob.contains("cài đặt")
        return hasTitle && hasOptions
    }

    private fun isBatteryOptScreen(nodes: List<UiNodeInfo>): Boolean {
        val blob = nodes.joinToString(" ") { it.labelLower }
        return blob.contains("ignore battery") ||
            blob.contains("battery optimization") ||
            blob.contains("let app always run") ||
            blob.contains("don't optimize") ||
            blob.contains("unrestricted")
    }

    private suspend fun handleCompleteActionChooser(
        initialNodes: List<UiNodeInfo>,
        pct: Int,
        onLog: (String) -> Unit
    ): List<UiNodeInfo> {
        var nodes = initialNodes
        logStep(pct, "Phát hiện hộp thoại 'Complete action using' (lần đầu cài app).", onLog)

        // 1. Chọn "Battery optimization" trước, nếu không có thì chọn "Settings"
        val batteryOpt = findByTexts(nodes, "Battery optimization", "Tối ưu hóa pin")
        val targetOption = batteryOpt ?: findByTexts(nodes, "Settings", "Cài đặt")
        if (targetOption != null) {
            tap(targetOption, pct, "Chooser -> ${targetOption.text.ifBlank { "Battery optimization" }}", onLog)
            delay(700)
            nodes = dumpUiNodes(pct, onLog)
        }

        // 2. Sau khi chọn mục, nút "JUST ONCE" mới sáng -> bấm JUST ONCE (fallback Always)
        val justOnce = findByTexts(nodes, "JUST ONCE", "Just once", "Chỉ lần này")
            ?: findByTexts(nodes, "ALWAYS", "Always", "Mọi lúc")
        if (justOnce != null) {
            tap(justOnce, pct, "Chooser -> ${justOnce.text.ifBlank { "JUST ONCE" }}", onLog)
            delay(1300)
            nodes = dumpUiNodes(pct, onLog)
        }

        // 3. Nếu vẫn kẹt ở chooser -> gửi BACK để quay về Security & Remote Features
        if (isCompleteActionChooser(nodes)) {
            logStep(pct, "Chooser vẫn hiển thị -> gửi phím BACK (4) để thoát hộp thoại.", onLog)
            runShell("input keyevent 4")
            delay(1100)
            nodes = dumpUiNodes(pct, onLog)
        }

        // 4. Nếu mở vào trang Battery Optimization -> bấm Allow / Don't optimize nếu có, sau đó BACK về AirDroid
        if (isBatteryOptScreen(nodes) && nodes.none { it.pkg == PACKAGE_NAME && it.labelLower.contains("security & remote") }) {
            val allowBtn = findByTexts(nodes, "Allow", "Cho phép", "Don't optimize", "Không tối ưu hóa", "OK")
            if (allowBtn != null) {
                tap(allowBtn, pct, "Battery optimization -> ${allowBtn.text.ifBlank { "Allow" }}", onLog)
                delay(1000)
                nodes = dumpUiNodes(pct, onLog)
            }
            if (nodes.none { it.pkg == PACKAGE_NAME }) {
                logStep(pct, "Đang ở ngoài AirDroid (Battery optimization) -> gửi BACK quay lại.", onLog)
                runShell("input keyevent 4")
                delay(1100)
                nodes = ensureAirDroidInForeground(pct, onLog)
            }
        }
        return nodes
    }

    private fun findSystemPermissionAllow(nodes: List<UiNodeInfo>): UiNodeInfo? {
        if (findUpdateCancelButton(nodes) != null) return null
        if (isEmailVerificationScreen(nodes)) return null
        val sysPkgs = setOf(
            "com.android.packageinstaller",
            "com.google.android.packageinstaller",
            "com.android.permissioncontroller",
            "com.google.android.permissioncontroller",
            "com.android.systemui",
            "android"
        )
        val dialogNodes = nodes.filter { it.pkg in sysPkgs }
        return findByTexts(dialogNodes, "While using the app", "Allow", "Start now", "OK", "Continue", "Accept")
            ?.takeIf { !it.className.contains("EditText", ignoreCase = true) }
    }

    private suspend fun ensureAirDroidInForeground(pct: Int, onLog: (String) -> Unit): List<UiNodeInfo> {
        var nodes = dumpUiNodes(pct, onLog)
        if (isPlayStore(nodes)) {
            logStep(pct, "Phát hiện lỡ mở Google Play (com.android.vending) -> quay lại $PACKAGE_NAME!", onLog)
            runShell("am force-stop com.android.vending >/dev/null 2>&1; monkey -p $PACKAGE_NAME -c android.intent.category.LAUNCHER 1 >/dev/null 2>&1")
            delay(2500)
            nodes = dumpUiNodes(pct, onLog)
        }
        return nodes
    }

    /**
     * Xử lý lặp lại cho đến khi sạch popup Update (Cancel), Quảng cáo (X / BACK) và màn hình Permission Request (Storage -> Continue / Allow).
     * Xác minh màn hình thực sự thay đổi sau mỗi thao tác!
     */
    private suspend fun clearBlockingPopupsAndStorage(
        initialNodes: List<UiNodeInfo>,
        pct: Int,
        onLog: (String) -> Unit
    ): Pair<List<UiNodeInfo>, String> {
        var nodes = initialNodes
        var updateCancelled = 0
        var adClosed = 0
        var storageHandled = 0
        var sysAllowed = 0

        for (round in 1..10) {
            // 1. Update available -> bấm Cancel & xác minh đã tắt
            val cancelBtn = findUpdateCancelButton(nodes)
            if (cancelBtn != null) {
                tap(cancelBtn, pct, "Update available -> Cancel", onLog)
                updateCancelled++
                delay(1200)
                nodes = ensureAirDroidInForeground(pct, onLog)
                continue
            }

            // 1b. Hộp thoại hệ thống "Complete action using" (Settings / Battery optimization)
            if (isCompleteActionChooser(nodes)) {
                nodes = handleCompleteActionChooser(nodes, pct, onLog)
                continue
            }

            // 2. Popup quảng cáo sau update (Sale / Buy Now) -> bấm X tròn bên dưới, nếu vẫn còn thì gửi BACK
            if (isPromoAdPopup(nodes)) {
                val closeBtn = findPromoAdCloseButton(nodes)
                if (closeBtn != null) {
                    tap(closeBtn, pct, "Đóng quảng cáo (nút X)", onLog)
                } else {
                    logStep(pct, "Phát hiện quảng cáo không có text nút X -> gửi phím BACK (4) để đóng!", onLog)
                    runShell("input keyevent 4")
                }
                delay(1300)
                var after = ensureAirDroidInForeground(pct, onLog)
                if (isPromoAdPopup(after)) {
                    logStep(pct, "Quảng cáo vẫn còn sau lần 1 -> gửi phím BACK (4) xác minh đóng!", onLog)
                    runShell("input keyevent 4")
                    delay(1200)
                    after = ensureAirDroidInForeground(pct, onLog)
                }
                if (!isPromoAdPopup(after)) {
                    adClosed++
                    logStep(pct, "OK: Đã xác minh đóng popup quảng cáo thành công.", onLog)
                }
                nodes = after
                continue
            }

            // 3. Màn hình Permission Request (Storage) -> bấm Continue & xác minh đã qua
            val storageContinue = findStorageContinueButton(nodes)
            if (storageContinue != null) {
                tap(storageContinue, pct, "Permission Request (Storage) -> Continue", onLog)
                storageHandled++
                delay(1500)
                var after = ensureAirDroidInForeground(pct, onLog)
                // Bấm Allow nếu popup quyền hệ thống bật ra ngay sau Continue
                val sysAllow = findSystemPermissionAllow(after)
                if (sysAllow != null) {
                    tap(sysAllow, pct, "System Allow (Storage)", onLog)
                    sysAllowed++
                    delay(1300)
                    after = ensureAirDroidInForeground(pct, onLog)
                }
                if (!isStoragePermissionScreen(after)) {
                    logStep(pct, "OK: Đã xác minh vượt qua màn hình Permission Request (Storage).", onLog)
                }
                nodes = after
                continue
            }

            // 4. Popup quyền hệ thống lẻ
            val sysAllow = findSystemPermissionAllow(nodes)
            if (sysAllow != null) {
                tap(sysAllow, pct, "System Allow", onLog)
                sysAllowed++
                delay(1200)
                nodes = ensureAirDroidInForeground(pct, onLog)
                continue
            }

            // 5. KingRoot sớm
            val kr = findKingRootAllow(nodes)
            if (kr != null) {
                tap(kr, pct, "KingRoot Allow sớm", onLog)
                delay(1200)
                nodes = ensureAirDroidInForeground(pct, onLog)
                continue
            }

            break
        }

        val popupParts = mutableListOf<String>()
        if (updateCancelled > 0) popupParts.add("Cancel Update ($updateCancelled)")
        if (adClosed > 0) popupParts.add("Đóng quảng cáo ($adClosed)")
        if (sysAllowed > 0) popupParts.add("System Allow ($sysAllowed)")
        val popupSummary = if (popupParts.isEmpty()) "Không có popup Update/quảng cáo" else popupParts.joinToString(", ")

        updateStep("popups", StepStatus.SUCCESS, popupSummary)
        if (storageHandled > 0) {
            updateStep("permission", StepStatus.SUCCESS, "Đã bấm Continue & xử lý quyền Storage")
        } else if (sysAllowed > 0) {
            updateStep("permission", StepStatus.SUCCESS, "Đã bấm Allow quyền hệ thống ($sysAllowed)")
        } else {
            updateStep("permission", StepStatus.SKIPPED, "Không hiện màn hình xin quyền Storage")
        }

        return Pair(nodes, popupSummary)
    }

    suspend fun startLogin(
        email: String,
        password: String,
        onProgress: (label: String, progress: Float) -> Unit,
        onLog: (String) -> Unit,
        onStepUpdate: ((List<AirDroidStepReport>) -> Unit)? = null
    ): AirDroidFlowState {
        stepListener = onStepUpdate
        skipWaitRequested = false
        resetSteps()

        if (email.isBlank() || password.isBlank()) {
            updateStep("check", StepStatus.ERROR, "Thiếu Email hoặc Mật khẩu")
            onProgress("Lỗi: thiếu Email hoặc Mật khẩu", 0f)
            logStep(0, "LỖI: Email hoặc Mật khẩu đang trống.", onLog)
            return AirDroidFlowState.ERROR
        }

        // Bước 1: Kiểm tra gói AirDroid
        updateStep("check", StepStatus.RUNNING, "Đang kiểm tra pm path $PACKAGE_NAME…")
        onProgress("Bước 1: Kiểm tra gói $PACKAGE_NAME…", 0.05f)
        val pkgCheck = runShell("pm path $PACKAGE_NAME").getOrDefault("").trim()
        if (pkgCheck.isBlank()) {
            updateStep("check", StepStatus.ERROR, "Chưa cài $PACKAGE_NAME trên Box")
            onProgress("Lỗi: Chưa cài $PACKAGE_NAME trên Box", 0.05f)
            logStep(5, "LỖI: Không tìm thấy gói $PACKAGE_NAME trên Box.", onLog)
            return AirDroidFlowState.ERROR
        }
        updateStep("check", StepStatus.SUCCESS, "Đã thấy $PACKAGE_NAME")
        logStep(5, "OK: Đã tìm thấy $PACKAGE_NAME ($pkgCheck)", onLog)

        // Cấp trước quyền chuẩn bằng pm grant để giảm bớt popup Storage nếu Android cho phép
        var preGranted = 0
        for (perm in STANDARD_PERMISSIONS) {
            val r = runShell("pm grant $PACKAGE_NAME $perm 2>&1")
            if (r.isSuccess && r.getOrDefault("").isBlank()) preGranted++
        }
        logStep(8, "Đã pm grant trước: OK $preGranted/${STANDARD_PERMISSIONS.size} quyền chuẩn.", onLog)

        // Bước 2: Mở AirDroid & chờ kỹ lần mở đầu tiên (tối đa ~22s)
        updateStep("launch", StepStatus.RUNNING, "Đang mở AirDroid và chờ tải giao diện…")
        onProgress("Bước 2: Đang mở AirDroid…", 0.12f)
        val launchRes = runShell("monkey -p $PACKAGE_NAME -c android.intent.category.LAUNCHER 1 2>&1")
        if (launchRes.isFailure) {
            updateStep("launch", StepStatus.ERROR, "Lỗi mở app AirDroid")
            onProgress("Lỗi mở app AirDroid", 0.12f)
            logStep(12, "LỖI mở $PACKAGE_NAME: ${launchRes.exceptionOrNull()?.message}", onLog)
            return AirDroidFlowState.ERROR
        }
        logStep(12, "OK: Đã mở AirDroid — chờ tải lần đầu (tối đa ~22s)…", onLog)

        var nodes = emptyList<UiNodeInfo>()
        var loadedInSec = 0
        for (attempt in 1..11) {
            if (interruptibleDelay(2000)) {
                logStep(12 + attempt, "Người dùng bấm Bỏ qua chờ — đọc màn hình ngay!", onLog)
                nodes = dumpUiNodes(12 + attempt, onLog)
                break
            }
            loadedInSec = attempt * 2
            val pctWait = 12 + attempt
            onProgress("Bước 2: Chờ giao diện AirDroid ($loadedInSec/22s)…", pctWait / 100f)
            nodes = dumpUiNodes(pctWait, onLog)
            if (isPlayStore(nodes)) {
                nodes = ensureAirDroidInForeground(pctWait, onLog)
                continue
            }
            if (hasVisibleContent(nodes) || isPromoAdPopup(nodes)) {
                logStep(pctWait, "OK: Đã đọc được màn hình sau ~${loadedInSec}s.", onLog)
                break
            }
        }
        if (hasVisibleContent(nodes) || isPromoAdPopup(nodes)) {
            updateStep("launch", StepStatus.SUCCESS, "Đã tải giao diện sau ~${loadedInSec}s")
        } else {
            updateStep("launch", StepStatus.WARNING, "Màn hình ít phần tử sau 22s")
        }

        // Bước 3 & 4: Đóng Update (Cancel), Quảng cáo (X / BACK) & cấp quyền Storage (Continue / Allow)
        updateStep("popups", StepStatus.RUNNING, "Đang quét Update / quảng cáo…")
        updateStep("permission", StepStatus.RUNNING, "Đang kiểm tra quyền Storage…")
        onProgress("Bước 3-4: Xử lý popup & quyền Storage…", 0.25f)
        val cleared = clearBlockingPopupsAndStorage(nodes, 26, onLog)
        nodes = cleared.first
        logStep(28, "Màn hình sau khi dọn popup: ${summarizeVisibleScreen(nodes)}", onLog)

        // Kiểm tra nếu đang đứng sẵn ở Verification Needed
        if (isEmailVerificationScreen(nodes)) {
            updateStep("login", StepStatus.SUCCESS, "Đã gửi đăng nhập trước đó")
            updateStep("verify", StepStatus.RUNNING, "Đang chờ bạn xác nhận Email…")
            onProgress("Tạm dừng: chờ xác nhận Email", 0.52f)
            return AirDroidFlowState.WAITING_EMAIL_VERIFY
        }

        // Kiểm tra nếu đã đăng nhập sẵn (đang ở màn Security / Remote Control)
        if (findSecurityIntroOk(nodes) != null || findRemoteControlRow(nodes) != null || findEnableRemoteButton(nodes) != null || findStillEnableButton(nodes) != null) {
            updateStep("login", StepStatus.SKIPPED, "Đã đăng nhập sẵn")
            updateStep("verify", StepStatus.SKIPPED, "Không cần xác nhận Email")
            return enablePermissionsAndRemote(onProgress, onLog)
        }

        // Bước 5: Vào form đăng nhập (Me -> Tap to sign in hoặc trực tiếp) & xác minh đã mở form
        updateStep("login", StepStatus.RUNNING, "Đang mở form Sign in…")
        var editTexts = nodes.filter { it.pkg == PACKAGE_NAME && it.className.contains("EditText", ignoreCase = true) }

        if (editTexts.isEmpty()) {
            val meTab = findByTexts(nodes, "Me", requiredPkg = PACKAGE_NAME)
            if (meTab != null) {
                onProgress("Bước 5: Bấm tab Me…", 0.30f)
                tap(meTab, 30, "Mở tab Me", onLog)
                delay(1800)
                nodes = ensureAirDroidInForeground(30, onLog)
                // Dọn tiếp popup quảng cáo / Storage nếu mới bật lên sau khi bấm Me
                nodes = clearBlockingPopupsAndStorage(nodes, 31, onLog).first
                logStep(31, "Trong tab Me: ${summarizeVisibleScreen(nodes)}", onLog)

                val tapToSignIn = findByTexts(
                    nodes,
                    "Tap to sign in", "Click to sign in", "Sign in or sign up", "Sign in", "Log in",
                    requiredPkg = PACKAGE_NAME
                )
                if (tapToSignIn != null) {
                    onProgress("Bước 5: Bấm Tap to sign in…", 0.34f)
                    tap(tapToSignIn, 34, "Tap to sign in (trong Me)", onLog)
                    // Chờ kỹ form tải xong ở lần mở đầu
                    for (w in 1..4) {
                        delay(1500)
                        nodes = ensureAirDroidInForeground(34, onLog)
                        nodes = clearBlockingPopupsAndStorage(nodes, 35, onLog).first
                        editTexts = nodes.filter { it.pkg == PACKAGE_NAME && it.className.contains("EditText", ignoreCase = true) }
                        if (editTexts.isNotEmpty()) break
                    }
                    logStep(36, "Sau Tap to sign in: ${summarizeVisibleScreen(nodes)}", onLog)
                } else {
                    logStep(34, "Trong tab Me không thấy 'Tap to sign in' (có thể đã đăng nhập sẵn).", onLog)
                }
            } else {
                val entrySignIn = findByTexts(
                    nodes,
                    "Tap to sign in", "Click to sign in", "Sign in with AirDroid", "Sign in", "Log in", "Get started",
                    requiredPkg = PACKAGE_NAME
                )
                if (entrySignIn != null) {
                    onProgress("Bước 5: Mở form Sign in…", 0.32f)
                    tap(entrySignIn, 32, "Mở form đăng nhập", onLog)
                    for (w in 1..4) {
                        delay(1500)
                        nodes = ensureAirDroidInForeground(33, onLog)
                        nodes = clearBlockingPopupsAndStorage(nodes, 34, onLog).first
                        editTexts = nodes.filter { it.pkg == PACKAGE_NAME && it.className.contains("EditText", ignoreCase = true) }
                        if (editTexts.isNotEmpty()) break
                    }
                }
            }
        }

        if (editTexts.isNotEmpty()) {
            val emailField = editTexts.firstOrNull {
                !it.password && (it.labelLower.contains("email") || it.labelLower.contains("account") || it.labelLower.contains("user") ||
                    it.resourceId.lowercase().contains("email") || it.resourceId.lowercase().contains("account"))
            } ?: editTexts.firstOrNull { !it.password } ?: editTexts.first()

            val passField = editTexts.firstOrNull {
                it.password || it.labelLower.contains("password") || it.resourceId.lowercase().contains("password")
            } ?: editTexts.getOrNull(1)

            updateStep("login", StepStatus.RUNNING, "Đang điền Email & Mật khẩu…")
            onProgress("Bước 5: Đang điền Email…", 0.38f)
            clearAndType(emailField, email.trim(), isSecret = false, pct = 38, label = "Email", onLog = onLog)

            if (passField != null) {
                onProgress("Bước 5: Đang điền Mật khẩu…", 0.44f)
                clearAndType(passField, password, isSecret = true, pct = 44, label = "Password", onLog = onLog)
            }

            // Ẩn bàn phím để nhìn rõ nút xanh Sign in bên dưới
            runShell("input keyevent 111")
            delay(700)
            nodes = ensureAirDroidInForeground(48, onLog)
            editTexts = nodes.filter { it.pkg == PACKAGE_NAME && it.className.contains("EditText", ignoreCase = true) }

            val submitBtn = findLoginSubmitButton(nodes, editTexts)
            onProgress("Bước 5: Bấm nút Sign in xanh lớn bên dưới…", 0.50f)
            if (submitBtn != null) {
                tap(submitBtn, 50, "Submit Sign in (nút xanh lớn bên dưới)", onLog)
                updateStep("login", StepStatus.SUCCESS, "Đã điền & bấm Sign in dưới @(${submitBtn.centerX},${submitBtn.centerY})")
            } else {
                runShell("input keyevent 66")
                updateStep("login", StepStatus.WARNING, "Không thấy nút Sign in xanh -> gửi phím Enter")
                logStep(50, "Không thấy nút Sign in xanh -> gửi Enter (66). ${summarizeVisibleScreen(nodes)}", onLog)
            }

            // Chờ & xác minh phản hồi sau Login (tối đa ~9s)
            for (i in 1..5) {
                delay(1800)
                nodes = ensureAirDroidInForeground(50 + i, onLog)
                if (isEmailVerificationScreen(nodes)) {
                    updateStep("verify", StepStatus.RUNNING, "Hiện bảng Verification Needed — chờ bạn xác nhận Email")
                    logStep(52, "TẠM DỪNG: Phát hiện Verification Needed — chờ người dùng xác nhận email!", onLog)
                    onProgress("Tạm dừng: hãy xác nhận Email rồi bấm Tiếp tục", 0.52f)
                    return AirDroidFlowState.WAITING_EMAIL_VERIFY
                }
                if (findSecurityIntroOk(nodes) != null || findRemoteControlRow(nodes) != null || isStoragePermissionScreen(nodes)) {
                    updateStep("verify", StepStatus.SKIPPED, "Không yêu cầu xác nhận Email")
                    break
                }
            }
            logStep(55, "Sau Submit Sign in: ${summarizeVisibleScreen(nodes)}", onLog)
        } else {
            updateStep("login", StepStatus.SKIPPED, "Không thấy form EditText (đã đăng nhập sẵn)")
            updateStep("verify", StepStatus.SKIPPED, "Không cần xác nhận Email")
        }

        if (isEmailVerificationScreen(nodes)) {
            updateStep("verify", StepStatus.RUNNING, "Hiện bảng Verification Needed — chờ bạn xác nhận Email")
            onProgress("Tạm dừng: hãy xác nhận Email rồi bấm Tiếp tục", 0.52f)
            return AirDroidFlowState.WAITING_EMAIL_VERIFY
        }

        return enablePermissionsAndRemote(onProgress, onLog)
    }

    private suspend fun dismissVerificationDialog(
        initialNodes: List<UiNodeInfo>,
        pct: Int,
        onLog: (String) -> Unit
    ): Pair<List<UiNodeInfo>, Boolean> {
        var nodes = initialNodes
        for (attempt in 1..5) {
            if (!isEmailVerificationScreen(nodes)) {
                return Pair(nodes, true)
            }
            logStep(pct, "Phát hiện bảng Verification Needed (lần $attempt/5) — đang đóng Got it…", onLog)
            val gotIt = findVerificationGotIt(nodes)
                ?: nodes.firstOrNull {
                    it.pkg == PACKAGE_NAME &&
                        (it.text.trim().equals("Got it", ignoreCase = true) ||
                            it.labelLower.contains("got it") ||
                            it.text.trim().equals("OK", ignoreCase = true))
                }
            if (gotIt != null && attempt <= 2) {
                tap(gotIt, pct, "Đóng Verification Needed (Got it #$attempt)", onLog)
            } else {
                // Fallback chắc chắn: gửi phím BACK để đóng Dialog kể cả khi tap trượt hoặc không bắt được node
                logStep(pct, "Gửi phím BACK (keyevent 4) để đóng Verification Needed (#$attempt)…", onLog)
                runShell("input keyevent 4")
            }
            delay(1300)
            nodes = ensureAirDroidInForeground(pct, onLog)
        }
        return Pair(nodes, !isEmailVerificationScreen(nodes))
    }

    suspend fun resumeAfterVerifyAndEnableRemote(
        email: String,
        password: String,
        onProgress: (label: String, progress: Float) -> Unit,
        onLog: (String) -> Unit,
        onStepUpdate: ((List<AirDroidStepReport>) -> Unit)? = null
    ): AirDroidFlowState {
        if (onStepUpdate != null) stepListener = onStepUpdate
        updateStep("verify", StepStatus.RUNNING, "Đang đóng bảng Got it & xác minh màn hình…")
        onProgress("Bước 6: Đang đóng bảng Got it…", 0.55f)
        logStep(55, "Người dùng đã xác nhận Email — bắt đầu đóng Got it & đăng nhập lại…", onLog)

        var nodes = ensureAirDroidInForeground(55, onLog)

        // 1. Đóng bắt buộc bảng Verification Needed (Got it -> BACK fallback) và xác minh đã tắt thật
        val dismissed = dismissVerificationDialog(nodes, 56, onLog)
        nodes = dismissed.first
        if (!dismissed.second) {
            logStep(56, "CẢNH BÁO: Chưa đóng được bảng Verification Needed sau 5 lần thử — ${summarizeVisibleScreen(nodes)}", onLog)
            updateStep("verify", StepStatus.ERROR, "Không đóng được bảng Got it — hãy bấm Got it thủ công rồi bấm Tiếp tục")
            onProgress("Không đóng được bảng Got it", 0.55f)
            return AirDroidFlowState.WAITING_EMAIL_VERIFY
        }
        logStep(56, "OK: Đã xác minh đóng bảng Got it thành công! Màn hình: ${summarizeVisibleScreen(nodes)}", onLog)

        // 2. Xử lý nếu còn sót popup Update (Cancel) / quảng cáo (X/BACK)
        val updateCancel = findUpdateCancelButton(nodes)
        if (updateCancel != null) {
            tap(updateCancel, 57, "Update available -> Cancel", onLog)
            delay(1100)
            nodes = ensureAirDroidInForeground(57, onLog)
        }

        // 3. Nếu ô Email trống thì điền lại; nếu đã còn sẵn thì giữ nguyên và bấm thẳng nút Sign in xanh dưới
        var editTexts = nodes.filter { it.pkg == PACKAGE_NAME && it.className.contains("EditText", ignoreCase = true) }
        val emailEmpty = editTexts.isNotEmpty() && editTexts.first().text.isBlank()
        if (editTexts.isNotEmpty() && emailEmpty && email.isNotBlank() && password.isNotBlank()) {
            updateStep("verify", StepStatus.RUNNING, "Ô Email trống -> đang điền lại…")
            val passField = editTexts.firstOrNull { it.password } ?: editTexts.getOrNull(1)
            clearAndType(editTexts.first(), email.trim(), isSecret = false, pct = 57, label = "Email", onLog = onLog)
            if (passField != null) {
                clearAndType(passField, password, isSecret = true, pct = 58, label = "Password", onLog = onLog)
            }
            runShell("input keyevent 111")
            delay(600)
            nodes = ensureAirDroidInForeground(58, onLog)
            editTexts = nodes.filter { it.pkg == PACKAGE_NAME && it.className.contains("EditText", ignoreCase = true) }
        }

        // 4. Bấm lại nút xanh "Sign in" LỚN BÊN DƯỚI để đăng nhập thật
        updateStep("verify", StepStatus.RUNNING, "Đã đóng Got it — đang bấm lại nút Sign in xanh dưới…")
        onProgress("Bước 6: Bấm lại nút Sign in xanh dưới…", 0.59f)
        val submitAgain = findLoginSubmitButton(nodes, editTexts)
        if (submitAgain != null) {
            tap(submitAgain, 59, "Sign in lại sau xác nhận Email (nút xanh lớn)", onLog)
        } else if (editTexts.isNotEmpty()) {
            logStep(59, "Không thấy nút Sign in xanh dưới -> gửi phím Enter (66). ${summarizeVisibleScreen(nodes)}", onLog)
            runShell("input keyevent 66")
        } else {
            logStep(59, "Không còn form Sign in (có thể đã đăng nhập xong) — ${summarizeVisibleScreen(nodes)}", onLog)
        }

        // 5. Chờ & xác minh đăng nhập lại thành công (tối đa ~8s)
        var verifiedLogin = false
        for (waitIdx in 1..4) {
            delay(2000)
            nodes = ensureAirDroidInForeground(59 + waitIdx, onLog)
            if (isEmailVerificationScreen(nodes)) {
                logStep(60, "CẢNH BÁO: Sau khi bấm Sign in lại, bảng Verification Needed vẫn hiện lại (chưa xác nhận email hoặc chậm đồng bộ).", onLog)
                updateStep("verify", StepStatus.WARNING, "Vẫn hiện Verification Needed — hãy kiểm tra link xác nhận trong email")
                onProgress("Vẫn còn yêu cầu xác nhận Email", 0.55f)
                return AirDroidFlowState.WAITING_EMAIL_VERIFY
            }
            val stillOnLogin = nodes.any { it.pkg == PACKAGE_NAME && it.className.contains("EditText", ignoreCase = true) }
            if (!stillOnLogin || findSecurityIntroOk(nodes) != null || findRemoteControlRow(nodes) != null || isStoragePermissionScreen(nodes)) {
                verifiedLogin = true
                logStep(60 + waitIdx, "OK: Đã rời màn hình đăng nhập sau lần Sign in lại!", onLog)
                break
            }
        }

        updateStep(
            "verify",
            if (verifiedLogin) StepStatus.SUCCESS else StepStatus.WARNING,
            if (verifiedLogin) "Đã đóng Got it & đăng nhập lại thành công" else "Đã đóng Got it & bấm Sign in lại (đang chờ chuyển màn)"
        )
        return enablePermissionsAndRemote(onProgress, onLog)
    }

    private suspend fun enablePermissionsAndRemote(
        onProgress: (label: String, progress: Float) -> Unit,
        onLog: (String) -> Unit
    ): AirDroidFlowState {
        var tappedSecurityOk = false
        var tappedRemoteRow = false
        var tappedEnableBtn = false
        var tappedStillEnable = false
        var kingRootTapped = 0
        var openedMeOnce = false

        for (step in 1..26) {
            val pct = (62 + step).coerceAtMost(84)
            var nodes = ensureAirDroidInForeground(pct, onLog)

            // 1. Luôn dọn Update (Cancel), Quảng cáo (X/BACK) và Storage Permission (Continue/Allow)
            val cancelBtn = findUpdateCancelButton(nodes)
            if (cancelBtn != null) {
                tap(cancelBtn, pct, "Update available -> Cancel", onLog)
                delay(1200)
                continue
            }
            if (isPromoAdPopup(nodes)) {
                nodes = clearBlockingPopupsAndStorage(nodes, pct, onLog).first
                continue
            }
            val storageContinue = findStorageContinueButton(nodes)
            if (storageContinue != null) {
                nodes = clearBlockingPopupsAndStorage(nodes, pct, onLog).first
                continue
            }

            // 1b. Hộp thoại "Complete action using" (Battery optimization / Settings -> JUST ONCE)
            if (isCompleteActionChooser(nodes)) {
                updateStep("sec_intro", StepStatus.RUNNING, "Đang xử lý hộp thoại Complete action using…")
                onProgress("Xử lý Complete action using (Battery optimization)…", 0.67f)
                nodes = handleCompleteActionChooser(nodes, pct, onLog)
                continue
            }

            // 2. KingRoot Allow
            val krBtn = findKingRootAllow(nodes)
            if (krBtn != null) {
                tap(krBtn, pct, "KingRoot Allow", onLog)
                kingRootTapped++
                delay(1300)
                continue
            }

            // 3. Popup Attention -> Still enable (xác minh đã tắt popup sau khi bấm)
            val stillBtn = findStillEnableButton(nodes)
            if (stillBtn != null) {
                updateStep("still_kr", StepStatus.RUNNING, "Đang bấm Still enable…")
                onProgress("Đang bấm Still enable…", 0.91f)
                tap(stillBtn, 91, "Attention -> Still enable", onLog)
                delay(1400)
                val checkAfter = ensureAirDroidInForeground(92, onLog)
                if (findStillEnableButton(checkAfter) == null) {
                    tappedStillEnable = true
                    logStep(92, "OK: Đã xác minh bấm Still enable thành công.", onLog)
                }
                break
            }

            // 4. Màn hình Remote Control có nút xanh "Enable remote control"
            val enableBtn = findEnableRemoteButton(nodes)
            if (enableBtn != null && !tappedEnableBtn) {
                updateStep("enable_wait", StepStatus.RUNNING, "Đang bấm Enable remote control & chờ 10s…")
                onProgress("Bước 9: Bấm Enable remote control…", 0.74f)
                tap(enableBtn, 74, "Enable remote control", onLog)
                tappedEnableBtn = true

                for (sec in 10 downTo 1) {
                    val pFloat = 0.75f + (10 - sec) * 0.014f
                    val pInt = (pFloat * 100).toInt()
                    onProgress("Bước 9: Đếm ngược chờ bật Remote (${sec}s)…", pFloat)
                    updateStep("enable_wait", StepStatus.RUNNING, "Đang đếm ngược chờ bật Remote: còn ${sec}s…")
                    if (sec == 10 || sec == 5 || sec == 1) {
                        logStep(pInt, "Đếm ngược 10s sau Enable remote control: còn ${sec}s…", onLog)
                    }
                    if (sec % 2 == 0) {
                        val watch = dumpUiNodes(pInt, onLog)
                        val krWatch = findKingRootAllow(watch)
                        if (krWatch != null) {
                            tap(krWatch, pInt, "KingRoot Allow (trong 10s)", onLog)
                            kingRootTapped++
                        }
                    }
                    if (interruptibleDelay(1000)) {
                        logStep(pInt, "Người dùng xác nhận đã xong -> Bỏ qua đếm ngược ${sec}s, sang bước Still enable ngay!", onLog)
                        break
                    }
                }
                updateStep("enable_wait", StepStatus.SUCCESS, "Đã bấm Enable & hoàn tất chờ")

                // Xác minh popup Attention -> bấm Still enable
                updateStep("still_kr", StepStatus.RUNNING, "Đang tìm nút Still enable sau 10s…")
                for (retry in 1..7) {
                    onProgress("Bước 10: Tìm nút Still enable ($retry/7)…", 0.91f)
                    val afterNodes = ensureAirDroidInForeground(91, onLog)
                    val krAfter = findKingRootAllow(afterNodes)
                    if (krAfter != null) {
                        tap(krAfter, 91, "KingRoot Allow (sau 10s)", onLog)
                        kingRootTapped++
                    }
                    val still = findStillEnableButton(afterNodes)
                    if (still != null) {
                        tap(still, 92, "Hết 10s -> Attention -> Still enable", onLog)
                        delay(1400)
                        val verifyAfter = ensureAirDroidInForeground(92, onLog)
                        if (findStillEnableButton(verifyAfter) == null) {
                            tappedStillEnable = true
                            logStep(92, "OK: Đã xác minh Still enable thành công.", onLog)
                            break
                        }
                    } else if (retry == 7) {
                        logStep(92, "CẢNH BÁO: Hết 10s chưa thấy nút Still enable — ${summarizeVisibleScreen(afterNodes)}", onLog)
                    }
                    delay(1200)
                }
                break
            }

            // 5. Màn hình danh sách Security & Remote Features -> chọn dòng "Remote Control"
            val remoteRow = findRemoteControlRow(nodes)
            if (remoteRow != null && !tappedRemoteRow) {
                updateStep("remote_row", StepStatus.RUNNING, "Đang bấm dòng Remote Control…")
                onProgress("Bước 8: Chọn mục Remote Control…", 0.71f)
                tap(remoteRow, 71, "Chọn dòng Remote Control", onLog)
                delay(1600)
                val afterRow = ensureAirDroidInForeground(71, onLog)
                if (findEnableRemoteButton(afterRow) != null || findRemoteControlRow(afterRow) == null) {
                    tappedRemoteRow = true
                    updateStep("remote_row", StepStatus.SUCCESS, "Đã vào màn Remote Control")
                } else {
                    updateStep("remote_row", StepStatus.WARNING, "Bấm Remote Control nhưng chưa chuyển màn — thử lại")
                }
                continue
            }

            // 6. Màn hình giới thiệu Security & Remote Features -> bấm OK
            val secOk = findSecurityIntroOk(nodes)
            if (secOk != null && !tappedSecurityOk) {
                updateStep("sec_intro", StepStatus.RUNNING, "Đang bấm OK…")
                onProgress("Bước 7: Bấm OK trên Security & Remote Features…", 0.68f)
                tap(secOk, 68, "Security & Remote Features -> OK", onLog)
                delay(1600)
                val afterOk = ensureAirDroidInForeground(68, onLog)
                if (findSecurityIntroOk(afterOk) == null) {
                    tappedSecurityOk = true
                    updateStep("sec_intro", StepStatus.SUCCESS, "Đã bấm OK & chuyển sang danh sách")
                }
                continue
            }

            // 7. Quyền hệ thống Android
            val sysAllow = findSystemPermissionAllow(nodes)
            if (sysAllow != null) {
                tap(sysAllow, pct, "System Allow", onLog)
                delay(1200)
                continue
            }

            // 8. Nếu ở trang chủ -> mở tab Me -> tìm "Security & Remote Features"
            val secMenu = findByTexts(nodes, "Security & Remote Features", "Security & Remote", requiredPkg = PACKAGE_NAME)
            if (secMenu != null) {
                tap(secMenu, pct, "Mở menu Security & Remote Features", onLog)
                delay(1400)
                continue
            }

            if (!openedMeOnce) {
                val meTab = findByTexts(nodes, "Me", requiredPkg = PACKAGE_NAME)
                if (meTab != null) {
                    tap(meTab, pct, "Mở tab Me tìm Security & Remote Features", onLog)
                    openedMeOnce = true
                    delay(1400)
                    continue
                }
            }

            logStep(pct, "Đang đọc màn hình (${step}/26): ${summarizeVisibleScreen(nodes)}", onLog)
            delay(1300)
        }

        if (!tappedSecurityOk) updateStep("sec_intro", StepStatus.SKIPPED, "Không hiện màn giới thiệu")
        if (!tappedRemoteRow) updateStep("remote_row", StepStatus.WARNING, "Chưa thấy dòng Remote Control")
        if (!tappedEnableBtn) updateStep("enable_wait", StepStatus.WARNING, "Chưa thấy nút Enable remote control")

        // Canh popup KingRoot "Allow" sau khi bấm Still enable
        for (i in 1..8) {
            val pctInt = 93 + (i * 6 / 8)
            onProgress("Bước 10: Canh popup KingRoot ($i/8)…", pctInt / 100f)
            if (interruptibleDelay(1600)) {
                logStep(pctInt, "Người dùng bấm Tiếp tục -> Bỏ qua canh KingRoot còn lại, về Home!", onLog)
                break
            }
            val watchNodes = dumpUiNodes(pctInt, onLog)
            val kr = findKingRootAllow(watchNodes)
            if (kr != null) {
                tap(kr, pctInt, "KingRoot Allow #$i", onLog)
                kingRootTapped++
            } else {
                val sysAllow = findSystemPermissionAllow(watchNodes)
                if (sysAllow != null) {
                    tap(sysAllow, pctInt, "System Allow #$i", onLog)
                }
            }
        }

        val krText = when {
            tappedStillEnable && kingRootTapped > 0 -> "Đã bấm Still enable & Allow KingRoot ($kingRootTapped lần)"
            tappedStillEnable -> "Đã bấm Still enable (không thấy KingRoot — bỏ qua)"
            kingRootTapped > 0 -> "Chưa thấy Still enable, đã bấm KingRoot Allow ($kingRootTapped lần)"
            else -> "Chưa thấy Still enable & KingRoot"
        }
        updateStep(
            "still_kr",
            if (tappedStillEnable || kingRootTapped > 0) StepStatus.SUCCESS else StepStatus.WARNING,
            krText
        )

        // Bấm phím HOME (keyevent 3) để quay về màn hình chính của Box
        runShell("input keyevent 3")
        logStep(99, "OK: Đã bấm nút HOME (keyevent 3) quay về màn hình chính.", onLog)
        updateStep(
            "still_kr",
            if (tappedStillEnable || kingRootTapped > 0) StepStatus.SUCCESS else StepStatus.WARNING,
            "$krText • Đã về Home"
        )
        onProgress("Hoàn tất thiết lập AirDroid Remote & đã về Home!", 1f)
        logStep(100, "HOÀN TẤT: $krText • Đã về màn hình chính.", onLog)
        return AirDroidFlowState.DONE
    }
}
