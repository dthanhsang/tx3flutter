package com.dts.androidbox.model

enum class NetworkScanMode {
    WIFI,
    HOTSPOT,
    CELLULAR_ONLY,
    UNKNOWN
}

data class DiscoveredDevice(
    val host: String,
    val port: Int = 5555,
    val viaHotspot: Boolean = false
) {
    val ip: String get() = host
}
