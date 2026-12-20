package com.dts.androidbox.model

enum class NetworkScanMode {
    WIFI,
    HOTSPOT,
    CELLULAR_ONLY,
    UNKNOWN
}

data class DiscoveredDevice(
    val ip: String,
    val port: Int = 5555,
    val viaHotspot: Boolean = false
)
