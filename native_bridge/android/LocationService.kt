package com.dts.androidbox.service

import android.annotation.SuppressLint
import android.content.Context
import android.location.Address
import android.location.Geocoder
import android.location.Location
import android.location.LocationListener
import android.location.LocationManager
import android.os.Build
import android.os.Bundle
import android.os.Looper
import com.google.gson.JsonParser
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.async
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.suspendCancellableCoroutine
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull
import java.net.HttpURLConnection
import java.net.URL
import java.util.Locale
import kotlin.coroutines.resume

data class ResolvedAddress(
    val latitude: Double,
    val longitude: Double,
    val addressText: String?, // null nếu chỉ lấy được tọa độ
    val accuracyMeters: Float? = null
)

class LocationService(private val context: Context) {

    fun isLocationEnabled(): Boolean {
        val lm = context.getSystemService(Context.LOCATION_SERVICE) as? LocationManager ?: return false
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            runCatching { lm.isLocationEnabled }.getOrDefault(false)
        } else {
            runCatching {
                lm.isProviderEnabled(LocationManager.GPS_PROVIDER) ||
                    lm.isProviderEnabled(LocationManager.NETWORK_PROVIDER)
            }.getOrDefault(false)
        }
    }

    @SuppressLint("MissingPermission")
    suspend fun getCurrentAddress(forceFresh: Boolean = false): ResolvedAddress? = withContext(Dispatchers.IO) {
        val lm = context.getSystemService(Context.LOCATION_SERVICE) as? LocationManager
            ?: return@withContext null

        val providers = buildList {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) add(LocationManager.FUSED_PROVIDER)
            add(LocationManager.GPS_PROVIDER)
            add(LocationManager.NETWORK_PROVIDER)
            add(LocationManager.PASSIVE_PROVIDER)
        }

        var best: Location? = null
        val now = System.currentTimeMillis()
        for (p in providers) {
            val loc = runCatching { lm.getLastKnownLocation(p) }.getOrNull() ?: continue
            val ageMs = now - loc.time
            if (ageMs > 5 * 60_000L && best != null) continue
            if (best == null || loc.accuracy < best.accuracy) {
                best = loc
            }
        }

        val needsFresh = forceFresh ||
            best == null ||
            (now - best.time) > 30_000L ||
            best.accuracy > 25f

        if (needsFresh) {
            val fresh = requestBestFreshLocation(lm)
            if (fresh != null) {
                best = if (best == null || fresh.accuracy <= best.accuracy || (now - best.time) > 30_000L) {
                    fresh
                } else {
                    best
                }
            }
        }

        val loc = best ?: return@withContext null
        val text = reverseGeocode(loc.latitude, loc.longitude)
        ResolvedAddress(
            latitude = loc.latitude,
            longitude = loc.longitude,
            addressText = text,
            accuracyMeters = if (loc.hasAccuracy()) loc.accuracy else null
        )
    }

    @SuppressLint("MissingPermission")
    private suspend fun requestBestFreshLocation(lm: LocationManager): Location? {
        val activeProviders = buildList {
            if (runCatching { lm.isProviderEnabled(LocationManager.GPS_PROVIDER) }.getOrDefault(false)) {
                add(LocationManager.GPS_PROVIDER)
            }
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S &&
                runCatching { lm.isProviderEnabled(LocationManager.FUSED_PROVIDER) }.getOrDefault(false)
            ) {
                add(LocationManager.FUSED_PROVIDER)
            }
            if (runCatching { lm.isProviderEnabled(LocationManager.NETWORK_PROVIDER) }.getOrDefault(false)) {
                add(LocationManager.NETWORK_PROVIDER)
            }
        }.distinct()

        if (activeProviders.isEmpty()) return null

        // Lắng nghe song song các provider trong tối đa 6.5s để chốt độ chính xác cao nhất (số nhà / ngõ ngách)
        return withTimeoutOrNull(6500L) {
            suspendCancellableCoroutine<Location?> { cont ->
                var bestSoFar: Location? = null
                var finishedCount = 0
                val lock = Any()
                val listeners = mutableListOf<LocationListener>()

                fun cleanup() {
                    listeners.forEach { l -> runCatching { lm.removeUpdates(l) } }
                    listeners.clear()
                }

                cont.invokeOnCancellation { cleanup() }

                val handler = android.os.Handler(Looper.getMainLooper())
                val finishRunnable = Runnable {
                    synchronized(lock) {
                        if (cont.isActive && bestSoFar != null) {
                            cleanup()
                            cont.resume(bestSoFar)
                        }
                    }
                }

                fun consider(loc: Location) {
                    var shouldResume: Location? = null
                    synchronized(lock) {
                        if (bestSoFar == null || loc.accuracy < bestSoFar!!.accuracy) {
                            bestSoFar = loc
                        }
                        if (bestSoFar!!.accuracy <= 12f && cont.isActive) {
                            shouldResume = bestSoFar
                        } else if (bestSoFar != null) {
                            // Nếu đã có vị trí chấp nhận được, đợi thêm tối đa 1.5s xem GPS vệ tinh có chốt nét hơn không
                            handler.removeCallbacks(finishRunnable)
                            handler.postDelayed(finishRunnable, 1500L)
                        }
                    }
                    if (shouldResume != null) {
                        handler.removeCallbacks(finishRunnable)
                        cleanup()
                        if (cont.isActive) cont.resume(shouldResume)
                    }
                }

                for (provider in activeProviders) {
                    val listener = object : LocationListener {
                        override fun onLocationChanged(location: Location) {
                            consider(location)
                        }

                        @Deprecated("Deprecated in Java")
                        override fun onStatusChanged(provider: String?, status: Int, extras: Bundle?) {}
                        override fun onProviderEnabled(provider: String) {}
                        override fun onProviderDisabled(provider: String) {
                            synchronized(lock) {
                                finishedCount++
                                if (finishedCount >= activeProviders.size && cont.isActive) {
                                    cleanup()
                                    cont.resume(bestSoFar)
                                }
                            }
                        }
                    }
                    listeners.add(listener)
                    runCatching {
                        lm.requestLocationUpdates(
                            provider,
                            0L,
                            0f,
                            listener,
                            Looper.getMainLooper()
                        )
                    }.onFailure {
                        synchronized(lock) {
                            finishedCount++
                            if (finishedCount >= activeProviders.size && cont.isActive) {
                                cleanup()
                                cont.resume(bestSoFar)
                            }
                        }
                    }
                }
            }
        }
    }

    /**
     * Giải mã địa chỉ chi tiết đến từng số nhà / ngõ ngách:
     * Chạy Android Geocoder (tối đa 3 kết quả) và đối chiếu với OpenStreetMap Nominatim (zoom=18)
     * nếu thiếu số nhà hoặc ngõ/ngách.
     */
    suspend fun reverseGeocode(lat: Double, lon: Double): String? = withContext(Dispatchers.IO) {
        coroutineScope {
            val sysDeferred = async { reverseGeocodeSystem(lat, lon) }
            val fromSystem = sysDeferred.await()

            if (!fromSystem.isNullOrBlank() && hasHouseOrAlleyDetail(fromSystem) && !looksLikeCoordinates(fromSystem)) {
                return@coroutineScope fromSystem
            }

            val fromOsm = reverseGeocodeNominatim(lat, lon)
            when {
                !fromOsm.isNullOrBlank() && hasHouseOrAlleyDetail(fromOsm) && !looksLikeCoordinates(fromOsm) -> fromOsm
                !fromOsm.isNullOrBlank() && (fromSystem.isNullOrBlank() || fromOsm.length > fromSystem.length + 6) -> fromOsm
                !fromSystem.isNullOrBlank() && !looksLikeCoordinates(fromSystem) -> fromSystem
                !fromOsm.isNullOrBlank() && !looksLikeCoordinates(fromOsm) -> fromOsm
                else -> null
            }
        }
    }

    private fun hasHouseOrAlleyDetail(text: String): Boolean {
        val lower = text.lowercase(Locale("vi", "VN"))
        val hasAlley = listOf("ngõ", "ngách", "hẻm", "kiệt", "số ", "tổ ", "khu ", "lô ", "phòng ").any { lower.contains(it) }
        val startsWithNumber = Regex("""^\s*\d+[/\-\w]*\s+""").containsMatchIn(text)
        return hasAlley || startsWithNumber
    }

    @Suppress("DEPRECATION")
    private suspend fun reverseGeocodeSystem(lat: Double, lon: Double): String? {
        if (!Geocoder.isPresent()) return null
        val geocoder = Geocoder(context, Locale("vi", "VN"))
        val list: List<Address>? = if (Build.VERSION.SDK_INT >= 33) {
            withTimeoutOrNull(4500L) {
                suspendCancellableCoroutine { cont ->
                    runCatching {
                        geocoder.getFromLocation(lat, lon, 3) { res ->
                            if (cont.isActive) cont.resume(res)
                        }
                    }.onFailure {
                        if (cont.isActive) cont.resume(null)
                    }
                }
            }
        } else {
            runCatching { geocoder.getFromLocation(lat, lon, 3) }.getOrNull()
        }
        if (list.isNullOrEmpty()) return null

        // Chấm điểm từng kết quả để ưu tiên địa chỉ có số nhà / ngõ / ngách chi tiết nhất
        val candidates = list.mapNotNull { addr -> formatAndroidAddress(addr) }
            .filter { !looksLikeCoordinates(it) }
        return candidates.maxByOrNull { s ->
            var score = s.length
            if (hasHouseOrAlleyDetail(s)) score += 100
            if (Regex("""\b\d+[/\-]?\d*\b""").containsMatchIn(s)) score += 25
            score
        }
    }

    private fun formatAndroidAddress(addr: Address): String? {
        val house = addr.subThoroughfare?.trim()?.takeIf { it.isNotEmpty() }
            ?: addr.featureName?.trim()?.takeIf {
                it.isNotEmpty() && it.length <= 16 && it.any { c -> c.isDigit() } && !looksLikeCoordinates(it)
            }
        val street = addr.thoroughfare?.trim()?.takeIf { it.isNotEmpty() }
        val streetLine = listOfNotNull(house, street).joinToString(" ").trim().takeIf { it.isNotEmpty() }

        val fullLine = addr.getAddressLine(0)?.trim()?.takeIf { it.isNotEmpty() && !looksLikeCoordinates(it) }
        val parts = listOfNotNull(
            streetLine,
            addr.subLocality?.trim()?.takeIf { it.isNotEmpty() },
            addr.locality?.trim()?.takeIf { it.isNotEmpty() },
            addr.subAdminArea?.trim()?.takeIf { it.isNotEmpty() },
            addr.adminArea?.trim()?.takeIf { it.isNotEmpty() }
        ).distinct()

        val joined = parts.joinToString(", ").trim()
        return when {
            !fullLine.isNullOrBlank() && hasHouseOrAlleyDetail(fullLine) -> fullLine
            joined.isNotBlank() && fullLine.isNullOrBlank() -> joined
            !fullLine.isNullOrBlank() && fullLine.length >= joined.length -> fullLine
            joined.isNotBlank() -> joined
            else -> fullLine
        }
    }

    private fun reverseGeocodeNominatim(lat: Double, lon: Double): String? = runCatching {
        val urlStr = "https://nominatim.openstreetmap.org/reverse?format=jsonv2&lat=$lat&lon=$lon&zoom=18&accept-language=vi&addressdetails=1"
        val conn = (URL(urlStr).openConnection() as HttpURLConnection).apply {
            requestMethod = "GET"
            connectTimeout = 7000
            readTimeout = 7000
            setRequestProperty("User-Agent", "DTS-Android/1.8")
            setRequestProperty("Accept", "application/json")
        }
        try {
            if (conn.responseCode !in 200..299) return null
            val body = conn.inputStream.bufferedReader().use { it.readText() }
            val root = JsonParser.parseString(body).asJsonObject
            val addr = root.getAsJsonObject("address")
            if (addr != null) {
                fun getStr(vararg keys: String): String? =
                    keys.firstNotNullOfOrNull { k ->
                        addr.get(k)?.takeIf { !it.isJsonNull }?.asString?.trim()?.takeIf { it.isNotEmpty() }
                    }

                val houseNumber = getStr("house_number")
                val houseName = getStr("house_name", "building", "amenity")
                val road = getStr("road", "pedestrian", "footway", "alley", "path", "street")
                val streetPart = listOfNotNull(houseNumber, road).joinToString(" ").trim().takeIf { it.isNotEmpty() }
                val alley = getStr("residential", "neighbourhood", "quarter", "hamlet")
                val ward = getStr("suburb", "village", "town")
                val district = getStr("city_district", "county", "district", "municipality")
                val city = getStr("city", "state", "province")

                val joined = listOfNotNull(
                    houseName?.takeIf { streetPart == null || !streetPart.contains(it, ignoreCase = true) },
                    streetPart,
                    alley?.takeIf { streetPart == null || !streetPart.contains(it, ignoreCase = true) },
                    ward,
                    district,
                    city
                ).distinct().joinToString(", ")
                if (joined.isNotBlank()) return joined
            }
            root.get("display_name")?.takeIf { !it.isJsonNull }?.asString?.trim()?.takeIf { it.isNotEmpty() }
        } finally {
            conn.disconnect()
        }
    }.getOrNull()

    fun looksLikeCoordinates(text: String): Boolean {
        val cleaned = text.trim()
        val regex = Regex("""^-?\d{1,3}(\.\d+)?\s*[,;\s]\s*-?\d{1,3}(\.\d+)?$""")
        if (regex.matches(cleaned)) return true
        val digits = cleaned.count { it.isDigit() }
        val letters = cleaned.count { it.isLetter() }
        return digits > 0 && letters == 0
    }

    suspend fun geocodeAddress(query: String): Pair<Double, Double>? = withContext(Dispatchers.IO) {
        val clean = query.trim()
        if (clean.length < 4) return@withContext null
        // 1. Thử Android Geocoder hệ thống
        val sys = runCatching {
            val geocoder = Geocoder(context, Locale("vi", "VN"))
            @Suppress("DEPRECATION")
            val list = geocoder.getFromLocationName(clean, 1)
            list?.firstOrNull()?.let { Pair(it.latitude, it.longitude) }
        }.getOrNull()
        if (sys != null) return@withContext sys

        // 2. Dự phòng Nominatim OpenStreetMap
        runCatching {
            val encoded = java.net.URLEncoder.encode(clean, "UTF-8")
            val url = URL("https://nominatim.openstreetmap.org/search?format=json&limit=1&countrycodes=vn&q=$encoded")
            val conn = (url.openConnection() as HttpURLConnection).apply {
                connectTimeout = 5000
                readTimeout = 5000
                setRequestProperty("User-Agent", "DTS-AndroidBox/2.17")
            }
            val body = conn.inputStream.bufferedReader().use { it.readText() }
            conn.disconnect()
            val arr = org.json.JSONArray(body)
            if (arr.length() > 0) {
                val obj = arr.getJSONObject(0)
                Pair(obj.getDouble("lat"), obj.getDouble("lon"))
            } else null
        }.getOrNull()
    }
}
