import Foundation
import Combine
import CoreLocation

@MainActor
final class LocationService: NSObject, ObservableObject, CLLocationManagerDelegate {
    @Published private(set) var lastLatitude: Double?
    @Published private(set) var lastLongitude: Double?
    @Published private(set) var lastAddress: String?
    @Published private(set) var isLocating = false
    @Published private(set) var statusMessage = "Chưa lấy vị trí máy"

    private let manager = CLLocationManager()
    private let geocoder = CLGeocoder()
    private var pendingContinuation: CheckedContinuation<(latitude: Double, longitude: Double, address: String?)?, Never>?

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyBest
    }

    var hasLocation: Bool {
        lastLatitude != nil && lastLongitude != nil
    }

    var shortSummary: String {
        if isLocating { return "Đang lấy vị trí GPS…" }
        if let address = lastAddress, !address.isEmpty { return address }
        if let lat = lastLatitude, let lon = lastLongitude {
            return String(format: "%.5f, %.5f", lat, lon)
        }
        return statusMessage
    }

    func requestCurrentLocation() async -> (latitude: Double, longitude: Double, address: String?)? {
        let status = manager.authorizationStatus
        if status == .denied || status == .restricted {
            statusMessage = "Chưa cấp quyền vị trí (Cài đặt > DTS ADB > Vị trí)."
            return nil
        }
        if status == .notDetermined {
            manager.requestWhenInUseAuthorization()
        }

        if let existing = pendingContinuation {
            existing.resume(returning: nil)
            pendingContinuation = nil
        }

        isLocating = true
        statusMessage = "Đang định vị iPhone…"

        let result = await withCheckedContinuation { continuation in
            pendingContinuation = continuation
            manager.requestLocation()

            DispatchQueue.main.asyncAfter(deadline: .now() + 10) { [weak self] in
                guard let self, let cont = self.pendingContinuation else { return }
                self.pendingContinuation = nil
                self.isLocating = false
                if let lat = self.lastLatitude, let lon = self.lastLongitude {
                    self.statusMessage = "Dùng vị trí gần nhất"
                    cont.resume(returning: (lat, lon, self.lastAddress))
                } else {
                    self.statusMessage = "Hết thời gian chờ GPS"
                    cont.resume(returning: nil)
                }
            }
        }
        return result
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let status = manager.authorizationStatus
        Task { @MainActor in
            switch status {
            case .authorizedWhenInUse, .authorizedAlways:
                if self.isLocating {
                    self.manager.requestLocation()
                }
            case .denied, .restricted:
                self.isLocating = false
                self.statusMessage = "Quyền vị trí bị từ chối."
                if let cont = self.pendingContinuation {
                    self.pendingContinuation = nil
                    cont.resume(returning: nil)
                }
            default:
                break
            }
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let loc = locations.last else { return }
        let lat = loc.coordinate.latitude
        let lon = loc.coordinate.longitude

        Task { @MainActor in
            self.lastLatitude = lat
            self.lastLongitude = lon
            self.statusMessage = "Đã lấy tọa độ GPS"

            let address = await self.reverseGeocode(location: loc)
            self.lastAddress = address
            if let address, !address.isEmpty {
                self.statusMessage = address
            }
            self.isLocating = false
            if let cont = self.pendingContinuation {
                self.pendingContinuation = nil
                cont.resume(returning: (lat, lon, address))
            }
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        let msg = error.localizedDescription
        Task { @MainActor in
            self.isLocating = false
            self.statusMessage = "Lỗi GPS: \(msg)"
            if let cont = self.pendingContinuation {
                self.pendingContinuation = nil
                cont.resume(returning: nil)
            }
        }
    }

    private func reverseGeocode(location: CLLocation) async -> String? {
        // Tầng 1: Apple CLGeocoder (vi_VN)
        let appleAddr = await reverseGeocodeApple(location: location)
        if let appleAddr, appleAddr.contains(",") && !Self.looksLikeCoordinates(appleAddr) {
            // Nếu Apple đã trả số nhà hoặc tên đường đầy đủ thì dùng luôn
            let first = appleAddr.split(separator: ",").first.map(String.init) ?? ""
            if first.rangeOfCharacter(from: .decimalDigits) != nil || first.localizedCaseInsensitiveContains("đường") || first.localizedCaseInsensitiveContains("ngõ") || first.localizedCaseInsensitiveContains("phố") {
                return appleAddr
            }
        }

        // Tầng 2: OpenStreetMap Nominatim (rất chi tiết số nhà, ngõ, ngách tại Việt Nam)
        if let osmAddr = await reverseGeocodeNominatim(location: location), !osmAddr.isEmpty {
            return osmAddr
        }
        return appleAddr
    }

    private func reverseGeocodeApple(location: CLLocation) async -> String? {
        await withCheckedContinuation { continuation in
            geocoder.cancelGeocode()
            geocoder.reverseGeocodeLocation(location, preferredLocale: Locale(identifier: "vi_VN")) { placemarks, _ in
                guard let p = placemarks?.first else {
                    continuation.resume(returning: nil)
                    return
                }

                let sub = p.subThoroughfare?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                let road = p.thoroughfare?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                let streetLine: String
                if !sub.isEmpty && !road.isEmpty {
                    streetLine = road.localizedCaseInsensitiveContains(sub) ? road : "\(sub) \(road)"
                } else {
                    streetLine = !road.isEmpty ? road : sub
                }

                var rawParts: [String] = []
                if let name = p.name?.trimmingCharacters(in: .whitespacesAndNewlines),
                   !name.isEmpty,
                   name != road,
                   name != sub,
                   !streetLine.localizedCaseInsensitiveContains(name),
                   !name.localizedCaseInsensitiveContains(streetLine) {
                    rawParts.append(name)
                }
                if !streetLine.isEmpty { rawParts.append(streetLine) }
                for field in [p.subLocality, p.subAdministrativeArea, p.locality, p.administrativeArea] {
                    if let v = field?.trimmingCharacters(in: .whitespacesAndNewlines), !v.isEmpty {
                        rawParts.append(v)
                    }
                }

                var unique: [String] = []
                for part in rawParts {
                    if !unique.contains(where: { $0.caseInsensitiveCompare(part) == .orderedSame }) {
                        unique.append(part)
                    }
                }
                continuation.resume(returning: unique.isEmpty ? nil : unique.joined(separator: ", "))
            }
        }
    }

    private func reverseGeocodeNominatim(location: CLLocation) async -> String? {
        let lat = location.coordinate.latitude
        let lon = location.coordinate.longitude
        guard let url = URL(string: "https://nominatim.openstreetmap.org/reverse?format=jsonv2&lat=\(lat)&lon=\(lon)&accept-language=vi&addressdetails=1") else {
            return nil
        }
        var req = URLRequest(url: url, timeoutInterval: 8)
        req.setValue("DTS-iOS/6.9", forHTTPHeaderField: "User-Agent")
        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }

        if let addr = json["address"] as? [String: Any] {
            let house = (addr["house_number"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let road = (addr["road"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let street: String
            if !house.isEmpty && !road.isEmpty {
                street = "\(house) \(road)"
            } else {
                street = !road.isEmpty ? road : house
            }

            let raw: [String] = [
                street,
                (addr["neighbourhood"] as? String) ?? (addr["quarter"] as? String) ?? (addr["hamlet"] as? String) ?? "",
                (addr["suburb"] as? String) ?? (addr["village"] as? String) ?? (addr["town"] as? String) ?? "",
                (addr["city_district"] as? String) ?? (addr["county"] as? String) ?? "",
                (addr["city"] as? String) ?? (addr["state"] as? String) ?? ""
            ].map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }

            var unique: [String] = []
            for part in raw {
                if !unique.contains(where: { $0.caseInsensitiveCompare(part) == .orderedSame }) {
                    unique.append(part)
                }
            }
            if !unique.isEmpty {
                return unique.joined(separator: ", ")
            }
        }
        if let display = (json["display_name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !display.isEmpty {
            let parts = display.split(separator: ",").prefix(5).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            return parts.joined(separator: ", ")
        }
        return nil
    }

    private static func looksLikeCoordinates(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.range(of: #"^-?\d+(\.\d+)?\s*,\s*-?\d+(\.\d+)?$"#, options: .regularExpression) != nil
    }

    func geocodeAddress(_ query: String) async -> (latitude: Double, longitude: Double)? {
        let clean = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard clean.count >= 4 else { return nil }

        // 1. Apple CLGeocoder
        if let placemarks = try? await CLGeocoder().geocodeAddressString(clean),
           let coord = placemarks.first?.location?.coordinate {
            return (coord.latitude, coord.longitude)
        }

        // 2. Fallback Nominatim OpenStreetMap
        guard let encoded = clean.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
              let url = URL(string: "https://nominatim.openstreetmap.org/search?format=json&limit=1&countrycodes=vn&q=\(encoded)") else {
            return nil
        }
        var req = URLRequest(url: url, timeoutInterval: 5)
        req.setValue("DTS-iOS/5.0", forHTTPHeaderField: "User-Agent")
        guard let (data, _) = try? await URLSession.shared.data(for: req),
              let arr = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]],
              let first = arr.first,
              let latStr = first["lat"] as? String,
              let lonStr = first["lon"] as? String,
              let lat = Double(latStr),
              let lon = Double(lonStr) else {
            return nil
        }
        return (lat, lon)
    }
}
