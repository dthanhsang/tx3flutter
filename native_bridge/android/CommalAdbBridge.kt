package com.dts.androidbox

import android.content.Context
import com.dts.androidbox.adb.DirectADBClient
import com.dts.androidbox.service.AirDroidAutomator
import com.dts.androidbox.service.NetworkScanner
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.launch
import java.io.File

/**
 * Cầu nối MethodChannel('com.dts.commal_tools/adb') kết nối trực tiếp Flutter với
 * DirectADBClient.kt, AirDroidAutomator.kt và NetworkScanner.kt theo đúng chữ ký hàm gốc.
 */
class CommalAdbBridge(private val context: Context) : MethodChannel.MethodCallHandler {
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
    private val adbClient = DirectADBClient(context)
    private val scanner = NetworkScanner()

    fun attach(messenger: BinaryMessenger) {
        MethodChannel(messenger, "com.dts.commal_tools/adb").setMethodCallHandler(this)
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "connect" -> {
                val host = call.argument<String>("host").orEmpty()
                val port = call.argument<Int>("port") ?: 5555
                scope.launch {
                    runCatching { adbClient.connect(host, port) }
                        .onSuccess { banner -> launch(Dispatchers.Main) { result.success(banner) } }
                        .onFailure { err ->
                            launch(Dispatchers.Main) {
                                result.error("ADB_CONNECT", err.message ?: "Không kết nối được ADB", null)
                            }
                        }
                }
            }
            "disconnect" -> {
                scope.launch {
                    runCatching { adbClient.disconnect() }
                    launch(Dispatchers.Main) { result.success(true) }
                }
            }
            "shell" -> {
                val cmd = call.argument<String>("command").orEmpty()
                scope.launch {
                    runCatching { adbClient.shell(cmd) }
                        .onSuccess { out -> launch(Dispatchers.Main) { result.success(out) } }
                        .onFailure { err ->
                            launch(Dispatchers.Main) {
                                result.error("ADB_SHELL", err.message ?: "Lỗi thực thi shell", null)
                            }
                        }
                }
            }
            "installApk" -> {
                val path = call.argument<String>("path").orEmpty()
                val file = File(path)
                if (!file.exists()) {
                    result.success("✗ Không tìm thấy file: ${file.name}")
                    return
                }
                scope.launch {
                    runCatching {
                        val bytes = file.readBytes()
                        adbClient.installApk(fileName = file.name, data = bytes)
                    }
                        .onSuccess { (ok, msg) ->
                            launch(Dispatchers.Main) {
                                result.success(if (ok) "✓ $msg" else "✗ $msg")
                            }
                        }
                        .onFailure { err ->
                            launch(Dispatchers.Main) {
                                result.success("✗ ${file.name}: ${err.message ?: "Lỗi cài APK"}")
                            }
                        }
                }
            }
            "scanLan" -> {
                val port = call.argument<Int>("port") ?: 5555
                scope.launch {
                    runCatching {
                        val info = scanner.detectNetwork()
                        scanner.scanSubnet(info = info, port = port).map { it.ip }
                    }
                        .onSuccess { list -> launch(Dispatchers.Main) { result.success(list) } }
                        .onFailure { err ->
                            launch(Dispatchers.Main) {
                                result.error("SCAN_ERR", err.message ?: "Lỗi quét LAN", null)
                            }
                        }
                }
            }
            "runAirDroid" -> {
                val email = call.argument<String>("email").orEmpty()
                val password = call.argument<String>("password").orEmpty()
                scope.launch {
                    runCatching {
                        val logs = mutableListOf<String>()
                        var lastStatus = "Đã chạy xong thiết lập AirDroid"
                        val automator = AirDroidAutomator { cmd ->
                            runCatching { adbClient.shell(cmd) }
                        }
                        val state = automator.startLogin(
                            email = email,
                            password = password,
                            onProgress = { label, _ -> lastStatus = label },
                            onLog = { line -> logs.add(line) }
                        )
                        "$lastStatus ($state)"
                    }
                        .onSuccess { msg -> launch(Dispatchers.Main) { result.success(msg) } }
                        .onFailure { err ->
                            launch(Dispatchers.Main) {
                                result.error("AIRDROID_ERR", err.message ?: "Lỗi cấu hình AirDroid", null)
                            }
                        }
                }
            }
            else -> result.notImplemented()
        }
    }
}
