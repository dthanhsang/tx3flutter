package com.dts.androidbox.adb

import android.content.Context
import android.util.Base64
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import java.io.BufferedInputStream
import java.io.BufferedOutputStream
import java.io.ByteArrayOutputStream
import java.io.DataInputStream
import java.io.File
import java.io.IOException
import java.math.BigInteger
import java.net.InetSocketAddress
import java.net.Socket
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.security.KeyFactory
import java.security.KeyPair
import java.security.KeyPairGenerator
import java.security.interfaces.RSAPublicKey
import java.security.spec.PKCS8EncodedKeySpec
import java.security.spec.X509EncodedKeySpec
import javax.crypto.Cipher

/**
 * Pure-Kotlin TCP/IP ADB client (supports CNXN, AUTH RSA SHA-1, OPEN, WRTE, OKAY, CLSE).
 * No native binaries or third-party ADB libraries required.
 */
class DirectADBClient(private val context: Context) {

    private companion object {
        const val A_CNXN = 0x4e584e43
        const val A_AUTH = 0x48545541
        const val A_OPEN = 0x4e45504f
        const val A_OKAY = 0x59414b4f
        const val A_CLSE = 0x45534c43
        const val A_WRTE = 0x45545257

        const val ADB_VERSION = 0x01000000
        const val MAX_DATA = 4096

        const val AUTH_TOKEN = 1
        const val AUTH_SIGNATURE = 2
        const val AUTH_RSAPUBLICKEY = 3

        val SHA1_DIGEST_INFO_PREFIX = byteArrayOf(
            0x30, 0x21, 0x30, 0x09, 0x06, 0x05, 0x2b, 0x0e,
            0x03, 0x02, 0x1a, 0x05, 0x00, 0x04, 0x14
        )
    }

    private data class AdbMessage(
        val command: Int,
        val arg0: Int,
        val arg1: Int,
        val data: ByteArray
    )

    private var socket: Socket? = null
    private var input: DataInputStream? = null
    private var output: BufferedOutputStream? = null
    private var nextLocalId = 1
    private val ioMutex = Mutex()
    private val keyPair: KeyPair by lazy { loadOrCreateKeyPair() }

    val isConnected: Boolean
        get() = socket?.let { it.isConnected && !it.isClosed } == true

    suspend fun connect(host: String, port: Int = 5555, timeoutMs: Int = 10000): String =
        withContext(Dispatchers.IO) {
            ioMutex.withLock {
                disconnectInternal()
                val s = Socket()
                s.tcpNoDelay = true
                s.soTimeout = timeoutMs
                s.connect(InetSocketAddress(host, port), timeoutMs)
                socket = s
                input = DataInputStream(BufferedInputStream(s.getInputStream()))
                output = BufferedOutputStream(s.getOutputStream())

                val banner = "host::features=shell_v2,cmd\u0000".toByteArray(Charsets.UTF_8)
                writeMessage(A_CNXN, ADB_VERSION, MAX_DATA, banner)

                var sentSignature = false
                var sentPubKey = false
                val deadline = System.currentTimeMillis() + 30000

                while (System.currentTimeMillis() < deadline) {
                    val msg = readMessage()
                    when (msg.command) {
                        A_CNXN -> {
                            return@withLock String(msg.data, Charsets.UTF_8).trimEnd('\u0000')
                        }
                        A_AUTH -> {
                            if (msg.arg0 == AUTH_TOKEN) {
                                if (!sentSignature) {
                                    val sig = signToken(msg.data)
                                    writeMessage(A_AUTH, AUTH_SIGNATURE, 0, sig)
                                    sentSignature = true
                                } else if (!sentPubKey) {
                                    val pub = encodeAdbPublicKey(keyPair.public as RSAPublicKey)
                                    writeMessage(A_AUTH, AUTH_RSAPUBLICKEY, 0, pub)
                                    sentPubKey = true
                                    s.soTimeout = 30000
                                } else {
                                    throw IOException("Box từ chối xác thực ADB RSA.")
                                }
                            }
                        }
                        else -> throw IOException("Phản hồi ADB không hợp lệ: 0x${msg.command.toString(16)}")
                    }
                }
                throw IOException("Hết thời gian chờ xác thực trên TV Box.")
            }
        }

    suspend fun disconnect() = withContext(Dispatchers.IO) {
        ioMutex.withLock { disconnectInternal() }
    }

    private fun disconnectInternal() {
        runCatching { socket?.close() }
        socket = null
        input = null
        output = null
    }

    suspend fun shell(command: String, timeoutMs: Int = 15000): String =
        withContext(Dispatchers.IO) {
            ioMutex.withLock {
                val s = socket ?: throw IOException("Chưa kết nối ADB.")
                val oldTimeout = s.soTimeout
                s.soTimeout = timeoutMs
                try {
                    val localId = nextLocalId++
                    val payload = "shell:$command\u0000".toByteArray(Charsets.UTF_8)
                    writeMessage(A_OPEN, localId, 0, payload)

                    var remoteId = 0
                    val result = ByteArrayOutputStream()

                    while (true) {
                        val msg = readMessage()
                        when (msg.command) {
                            A_OKAY -> {
                                if (msg.arg1 == localId) remoteId = msg.arg0
                            }
                            A_WRTE -> {
                                if (msg.arg1 == localId) {
                                    if (remoteId == 0) remoteId = msg.arg0
                                    result.write(msg.data)
                                    writeMessage(A_OKAY, localId, remoteId, ByteArray(0))
                                }
                            }
                            A_CLSE -> {
                                if (msg.arg1 == localId || msg.arg0 == remoteId) {
                                    if (remoteId != 0) {
                                        runCatching {
                                            writeMessage(A_CLSE, localId, remoteId, ByteArray(0))
                                        }
                                    }
                                    break
                                }
                            }
                        }
                    }
                    result.toString("UTF-8")
                } finally {
                    runCatching { s.soTimeout = oldTimeout }
                }
            }
        }

    suspend fun pushFile(
        remotePath: String,
        data: ByteArray,
        timeoutMs: Int = 120000,
        onProgress: (Float) -> Unit = {}
    ) = withContext(Dispatchers.IO) {
        ioMutex.withLock {
            val s = socket ?: throw IOException("Chưa kết nối ADB.")
            val oldTimeout = s.soTimeout
            s.soTimeout = timeoutMs
            try {
                val localId = nextLocalId++
                writeMessage(A_OPEN, localId, 0, "sync:\u0000".toByteArray(Charsets.UTF_8))

                var remoteId = 0
                while (true) {
                    val msg = readMessage()
                    if (msg.command == A_OKAY && msg.arg1 == localId) {
                        remoteId = msg.arg0
                        break
                    } else if (msg.command == A_CLSE && msg.arg1 == localId) {
                        throw IOException("Box từ chối mở luồng sync ADB.")
                    }
                }

                fun sendSyncFrame(bytes: ByteArray) {
                    var offset = 0
                    val maxChunk = 3500
                    while (offset < bytes.size) {
                        val end = minOf(offset + maxChunk, bytes.size)
                        val chunk = bytes.copyOfRange(offset, end)
                        writeMessage(A_WRTE, localId, remoteId, chunk)
                        while (true) {
                            val ack = readMessage()
                            if (ack.command == A_OKAY && ack.arg1 == localId) break
                            if (ack.command == A_CLSE && (ack.arg1 == localId || ack.arg0 == remoteId)) {
                                throw IOException("Mất kết nối ADB khi đang gửi file APK.")
                            }
                        }
                        offset = end
                    }
                }

                fun syncHeader(tag: String, len: Int): ByteArray {
                    val buf = ByteBuffer.allocate(8).order(ByteOrder.LITTLE_ENDIAN)
                    buf.put(tag.toByteArray(Charsets.US_ASCII))
                    buf.putInt(len)
                    return buf.array()
                }

                val spec = "$remotePath,0644".toByteArray(Charsets.UTF_8)
                sendSyncFrame(syncHeader("SEND", spec.size) + spec)

                val total = data.size.coerceAtLeast(1)
                var sent = 0
                val fileChunkSize = 32768
                while (sent < data.size) {
                    val end = minOf(sent + fileChunkSize, data.size)
                    val part = data.copyOfRange(sent, end)
                    sendSyncFrame(syncHeader("DATA", part.size) + part)
                    sent = end
                    onProgress((sent.toFloat() / total.toFloat()).coerceIn(0f, 1f))
                }

                val mtimeSec = (System.currentTimeMillis() / 1000L).toInt()
                sendSyncFrame(syncHeader("DONE", mtimeSec))

                val respBuf = ByteArrayOutputStream()
                while (respBuf.size() < 8) {
                    val msg = readMessage()
                    if (msg.command == A_WRTE && msg.arg1 == localId) {
                        respBuf.write(msg.data)
                        writeMessage(A_OKAY, localId, remoteId, ByteArray(0))
                    } else if (msg.command == A_CLSE && (msg.arg1 == localId || msg.arg0 == remoteId)) {
                        break
                    }
                }
                val respBytes = respBuf.toByteArray()
                if (respBytes.size >= 4) {
                    val statusTag = String(respBytes, 0, 4, Charsets.US_ASCII)
                    if (statusTag == "FAIL") {
                        val msgText = if (respBytes.size > 8) {
                            String(respBytes, 8, respBytes.size - 8, Charsets.UTF_8)
                        } else "Không rõ nguyên nhân"
                        throw IOException("Gửi APK thất bại: $msgText")
                    }
                }

                runCatching {
                    writeMessage(A_WRTE, localId, remoteId, syncHeader("QUIT", 0))
                    writeMessage(A_CLSE, localId, remoteId, ByteArray(0))
                }
            } finally {
                runCatching { s.soTimeout = oldTimeout }
            }
        }
    }

    suspend fun installApk(
        fileName: String,
        data: ByteArray,
        onProgress: (String, Float) -> Unit = { _, _ -> }
    ): Pair<Boolean, String> {
        val remotePath = "/data/local/tmp/dts_install.apk"
        return try {
            onProgress("Đang đẩy $fileName (${data.size / 1024} KB)…", 0.05f)
            pushFile(remotePath, data) { p ->
                onProgress("Đang đẩy $fileName (${(p * 100).toInt()}%)…", 0.05f + p * 0.70f)
            }
            onProgress("Đang cài đặt $fileName trên Box…", 0.85f)
            val out = shell("pm install -r -d $remotePath", timeoutMs = 120000)
            runCatching { shell("rm -f $remotePath", timeoutMs = 10000) }
            val trimmed = out.trim()
            if (trimmed.contains("Success", ignoreCase = true)) {
                onProgress("Hoàn tất cài $fileName", 1f)
                true to "Cài thành công: $fileName"
            } else {
                false to "Thất bại ($fileName): ${trimmed.ifBlank { "Không có phản hồi" }}"
            }
        } catch (e: Exception) {
            runCatching { shell("rm -f $remotePath", timeoutMs = 8000) }
            false to "Lỗi cài $fileName: ${e.message ?: "Không rõ"}"
        }
    }

    private fun writeMessage(command: Int, arg0: Int, arg1: Int, data: ByteArray) {
        val out = output ?: throw IOException("Luồng ghi ADB đã đóng.")
        var checksum = 0
        for (b in data) {
            checksum += (b.toInt() and 0xFF)
        }
        val header = ByteBuffer.allocate(24).order(ByteOrder.LITTLE_ENDIAN)
        header.putInt(command)
        header.putInt(arg0)
        header.putInt(arg1)
        header.putInt(data.size)
        header.putInt(checksum)
        header.putInt(command.inv())
        out.write(header.array())
        if (data.isNotEmpty()) out.write(data)
        out.flush()
    }

    private fun readMessage(): AdbMessage {
        val inp = input ?: throw IOException("Luồng đọc ADB đã đóng.")
        val headerBytes = ByteArray(24)
        inp.readFully(headerBytes)
        val header = ByteBuffer.wrap(headerBytes).order(ByteOrder.LITTLE_ENDIAN)
        val command = header.int
        val arg0 = header.int
        val arg1 = header.int
        val length = header.int
        header.int // checksum
        header.int // magic
        val data = if (length > 0) {
            ByteArray(length).also { inp.readFully(it) }
        } else {
            ByteArray(0)
        }
        return AdbMessage(command, arg0, arg1, data)
    }

    private fun loadOrCreateKeyPair(): KeyPair {
        val dir = File(context.filesDir, "adb_keys").apply { mkdirs() }
        val privFile = File(dir, "adbkey.pk8")
        val pubFile = File(dir, "adbkey.x509")
        if (privFile.exists() && pubFile.exists()) {
            runCatching {
                val kf = KeyFactory.getInstance("RSA")
                val priv = kf.generatePrivate(PKCS8EncodedKeySpec(privFile.readBytes()))
                val pub = kf.generatePublic(X509EncodedKeySpec(pubFile.readBytes()))
                return KeyPair(pub, priv)
            }
        }
        val kpg = KeyPairGenerator.getInstance("RSA")
        kpg.initialize(2048)
        val kp = kpg.generateKeyPair()
        privFile.writeBytes(kp.private.encoded)
        pubFile.writeBytes(kp.public.encoded)
        return kp
    }

    private fun signToken(token: ByteArray): ByteArray {
        val cipher = Cipher.getInstance("RSA/ECB/PKCS1Padding")
        cipher.init(Cipher.ENCRYPT_MODE, keyPair.private)
        val digestInfo = SHA1_DIGEST_INFO_PREFIX + token
        return cipher.doFinal(digestInfo)
    }

    private fun encodeAdbPublicKey(pubKey: RSAPublicKey): ByteArray {
        val modulus = pubKey.modulus
        val words = 64
        val r32 = BigInteger.ONE.shiftLeft(32)
        val r = BigInteger.ONE.shiftLeft(2048)
        val rr = r.multiply(r).mod(modulus)
        val n0inv = modulus.mod(r32).modInverse(r32).negate().mod(r32)

        val buf = ByteBuffer.allocate(524).order(ByteOrder.LITTLE_ENDIAN)
        buf.putInt(words)
        buf.putInt(n0inv.toInt())

        var n = modulus
        for (i in 0 until words) {
            buf.putInt(n.mod(r32).toInt())
            n = n.shiftRight(32)
        }
        var rrTmp = rr
        for (i in 0 until words) {
            buf.putInt(rrTmp.mod(r32).toInt())
            rrTmp = rrTmp.shiftRight(32)
        }
        buf.putInt(pubKey.publicExponent.toInt())

        val b64 = Base64.encodeToString(buf.array(), Base64.NO_WRAP)
        return "$b64 dts@android\u0000".toByteArray(Charsets.UTF_8)
    }
}
