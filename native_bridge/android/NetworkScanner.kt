package com.dts.androidbox.service

import com.dts.androidbox.model.DiscoveredDevice
import com.dts.androidbox.model.NetworkScanMode
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.sync.Semaphore
import kotlinx.coroutines.sync.withPermit
import kotlinx.coroutines.withContext
import java.net.Inet4Address
import java.net.InetSocketAddress
import java.net.NetworkInterface
import java.net.Socket

data class NetworkInfo(
    val mode: NetworkScanMode,
    val localIp: String?,
    val subnetPrefix: String?,
    val interfaceName: String?
)

class NetworkScanner {

    fun detectNetwork(): NetworkInfo {
        val interfaces = runCatching { NetworkInterface.getNetworkInterfaces()?.toList() }
            .getOrNull()
            .orEmpty()
            .filter { runCatching { it.isUp && !it.isLoopback }.getOrDefault(false) }

        var hotspotCandidate: NetworkInfo? = null
        var wifiCandidate: NetworkInfo? = null
        var hasCellular = false

        for (iface in interfaces) {
            val name = iface.name.lowercase()
            val ipv4 = iface.inetAddresses.toList()
                .filterIsInstance<Inet4Address>()
                .firstOrNull { !it.isLoopbackAddress }
                ?.hostAddress ?: continue

            val parts = ipv4.split(".")
            if (parts.size != 4) continue
            val prefix = "${parts[0]}.${parts[1]}.${parts[2]}"

            val isHotspotName = name.startsWith("ap") || name.startsWith("swlan") ||
                name.startsWith("softap") || name.startsWith("wlan1") ||
                name.startsWith("rndis") || name.startsWith("bridge")
            val isHotspotSubnet = prefix == "192.168.43" || prefix == "172.20.10"

            when {
                isHotspotName || isHotspotSubnet -> {
                    hotspotCandidate = NetworkInfo(NetworkScanMode.HOTSPOT, ipv4, prefix, iface.name)
                }
                name.startsWith("wlan") || name.startsWith("eth") -> {
                    wifiCandidate = NetworkInfo(NetworkScanMode.WIFI, ipv4, prefix, iface.name)
                }
                name.startsWith("rmnet") || name.startsWith("ccmni") || name.startsWith("pdp") -> {
                    hasCellular = true
                }
            }
        }

        return hotspotCandidate
            ?: wifiCandidate
            ?: if (hasCellular) NetworkInfo(NetworkScanMode.CELLULAR_ONLY, null, null, null)
            else NetworkInfo(NetworkScanMode.UNKNOWN, null, null, null)
    }

    suspend fun scanSubnet(
        info: NetworkInfo,
        port: Int = 5555,
        timeoutMs: Int = 450,
        onProgress: (Float) -> Unit = {}
    ): List<DiscoveredDevice> = withContext(Dispatchers.IO) {
        val prefix = info.subnetPrefix ?: return@withContext emptyList()
        if (info.mode == NetworkScanMode.CELLULAR_ONLY) return@withContext emptyList()

        val targets = if (info.mode == NetworkScanMode.HOTSPOT && prefix == "172.20.10") {
            (2..14).map { "$prefix.$it" }
        } else {
            (1..254).map { "$prefix.$it" }
        }.filter { it != info.localIp }

        val semaphore = Semaphore(48)
        var done = 0
        val total = targets.size.coerceAtLeast(1)

        coroutineScope {
            targets.map { host ->
                async(Dispatchers.IO) {
                    val reachable = semaphore.withPermit {
                        runCatching {
                            Socket().use { s ->
                                s.connect(InetSocketAddress(host, port), timeoutMs)
                                true
                            }
                        }.getOrDefault(false)
                    }
                    synchronized(this@coroutineScope) {
                        done++
                        onProgress(done.toFloat() / total.toFloat())
                    }
                    if (reachable) DiscoveredDevice(host, port, info.mode == NetworkScanMode.HOTSPOT)
                    else null
                }
            }.awaitAll().filterNotNull().sortedBy {
                it.host.substringAfterLast(".").toIntOrNull() ?: 999
            }
        }
    }
}
