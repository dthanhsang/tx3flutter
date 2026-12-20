import 'package:geocoding/geocoding.dart';
import 'package:geolocator/geolocator.dart';

class ResolvedLocation {
  final double latitude;
  final double longitude;
  final String address;
  final double accuracyMeters;

  const ResolvedLocation({
    required this.latitude,
    required this.longitude,
    required this.address,
    required this.accuracyMeters,
  });
}

class LocationService {
  static Future<ResolvedLocation?> fetchCurrentLocation() async {
    try {
      final serviceEnabled = await Geolocator.isLocationServiceEnabled();
      if (!serviceEnabled) return null;

      var perm = await Geolocator.checkPermission();
      if (perm == LocationPermission.denied) {
        perm = await Geolocator.requestPermission();
      }
      if (perm == LocationPermission.denied || perm == LocationPermission.deniedForever) {
        return null;
      }

      final pos = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.high,
          timeLimit: Duration(seconds: 12),
        ),
      );
      String addr = '';
      try {
        final marks = await placemarkFromCoordinates(pos.latitude, pos.longitude);
        if (marks.isNotEmpty) {
          final m = marks.first;
          addr = [m.street, m.subLocality, m.locality, m.administrativeArea]
              .where((e) => (e ?? '').trim().isNotEmpty)
              .join(', ');
        }
      } catch (_) {}

      return ResolvedLocation(
        latitude: pos.latitude,
        longitude: pos.longitude,
        address: addr,
        accuracyMeters: pos.accuracy,
      );
    } catch (_) {
      return null;
    }
  }
}
