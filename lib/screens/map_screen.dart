import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';
import '../services/app_store.dart';
import '../theme/commal_theme.dart';

class MapScreen extends StatelessWidget {
  const MapScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final p = CommalPalette.of(context);
    final store = context.watch<AppStore>();
    final located = store.installations.where((e) => e.hasLocation).toList();
    final center = located.isNotEmpty
        ? LatLng(located.first.latitude!, located.first.longitude!)
        : LatLng(store.cachedLat ?? 21.0278, store.cachedLon ?? 105.8342);

    return Scaffold(
      appBar: AppBar(title: Text('Bản đồ Box (${located.length})')),
      body: FlutterMap(
        options: MapOptions(initialCenter: center, initialZoom: 13),
        children: [
          TileLayer(
            urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
            userAgentPackageName: 'com.dts.androidbox',
          ),
          MarkerLayer(
            markers: located.map((item) => Marker(
                  point: LatLng(item.latitude!, item.longitude!),
                  width: 44,
                  height: 44,
                  child: GestureDetector(
                    onTap: () {
                      showModalBottomSheet(
                        context: context,
                        builder: (ctx) => Padding(
                          padding: const EdgeInsets.all(16),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(item.macAddress, style: TextStyle(fontFamily: 'monospace', fontWeight: FontWeight.bold, fontSize: 16, color: p.accent)),
                              if (item.address.isNotEmpty) Text(item.address, style: TextStyle(color: p.textPrimary)),
                              Text('${item.service.label} • ${item.actionType.label}', style: TextStyle(color: p.textSecondary, fontSize: 12)),
                              const SizedBox(height: 10),
                              SizedBox(
                                width: double.infinity,
                                child: FilledButton.icon(
                                  onPressed: () {
                                    launchUrl(Uri.parse('https://maps.google.com/?q=${item.latitude},${item.longitude}'), mode: LaunchMode.externalApplication);
                                  },
                                  icon: const Icon(Icons.directions_rounded),
                                  label: const Text('Chỉ đường trên Google Maps'),
                                ),
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                    child: Icon(Icons.location_on_rounded, color: p.danger, size: 38),
                  ),
                )).toList(),
          ),
        ],
      ),
    );
  }
}
