enum BoxServiceType {
  international('Quốc tế'),
  japanese('Nhật'),
  newhome('Newhome'),
  sakura('Sakura');

  final String label;
  const BoxServiceType(this.label);

  bool get needsTwoIds => this != BoxServiceType.international;
}

enum InstallationActionType {
  newInstall('Lắp đặt mới'),
  reinstall('Cài lại'),
  switchService('Đổi dịch vụ'),
  retrieve('Thu hồi');

  final String label;
  const InstallationActionType(this.label);
}

enum WarehouseStatus {
  inStock('Trong kho'),
  carried('Mang đi'),
  installed('Đã lắp'),
  faulty('Lỗi / BH');

  final String label;
  const WarehouseStatus(this.label);
}

String normalizeMac(String raw) {
  final clean = raw.replaceAll(RegExp(r'[^0-9a-fA-F]'), '').toUpperCase();
  if (clean.length == 12) {
    final parts = <String>[];
    for (var i = 0; i < 12; i += 2) {
      parts.add(clean.substring(i, i + 2));
    }
    return parts.join(':');
  }
  return raw.trim().toUpperCase();
}

String canonicalOcrMac(String raw) {
  final clean = normalizeMac(raw).replaceAll(RegExp(r'[^0-9A-Z]'), '');
  const map = {'O': '0', 'I': '1', 'L': '1', 'Z': '2', 'S': '5', 'G': '6', 'B': '8'};
  return clean.split('').map((c) => map[c] ?? c).join();
}

bool isPlaceholderMac(String mac) => mac.toUpperCase().startsWith('CHUA-MAC-');

class DtsAccount {
  final String name;
  final String email;
  final String idToken;

  const DtsAccount({
    required this.name,
    required this.email,
    this.idToken = '',
  });
}

class WarehouseBox {
  final String id;
  String mac;
  String model;
  String source;
  WarehouseStatus status;
  String note;
  final DateTime importedAt;

  WarehouseBox({
    required this.id,
    required this.mac,
    this.model = 'TX3 Mini 2/16',
    this.source = 'Lô mới',
    this.status = WarehouseStatus.inStock,
    this.note = '',
    DateTime? importedAt,
  }) : importedAt = importedAt ?? DateTime.now();

  Map<String, dynamic> toJson() => {
        'id': id,
        'mac': mac,
        'model': model,
        'source': source,
        'status': status.name,
        'note': note,
        'importedAt': importedAt.millisecondsSinceEpoch,
      };

  factory WarehouseBox.fromJson(Map<String, dynamic> j) => WarehouseBox(
        id: j['id'] as String? ?? DateTime.now().microsecondsSinceEpoch.toString(),
        mac: j['mac'] as String? ?? '',
        model: j['model'] as String? ?? 'TX3 Mini 2/16',
        source: j['source'] as String? ?? 'Lô mới',
        status: WarehouseStatus.values.firstWhere(
          (e) => e.name == j['status'],
          orElse: () => WarehouseStatus.inStock,
        ),
        note: j['note'] as String? ?? '',
        importedAt: DateTime.fromMillisecondsSinceEpoch(
          (j['importedAt'] as num?)?.toInt() ?? DateTime.now().millisecondsSinceEpoch,
        ),
      );
}

class BoxInstallation {
  final String id;
  String macAddress;
  BoxServiceType service;
  InstallationActionType actionType;
  String internationalId;
  String serviceId;
  String room;
  String address;
  String note;
  double? latitude;
  double? longitude;
  int? expiryDays;
  DateTime? expiryAt;
  List<String> photoPaths;
  final DateTime installedAt;

  BoxInstallation({
    required this.id,
    required this.macAddress,
    required this.service,
    required this.actionType,
    this.internationalId = '',
    this.serviceId = '',
    this.room = '',
    this.address = '',
    this.note = '',
    this.latitude,
    this.longitude,
    this.expiryDays,
    this.expiryAt,
    List<String>? photoPaths,
    DateTime? installedAt,
  })  : photoPaths = photoPaths ?? [],
        installedAt = installedAt ?? DateTime.now();

  bool get hasLocation => latitude != null && longitude != null;

  int? get remainingDays {
    final exp = expiryAt;
    if (exp == null) return null;
    return (exp.difference(DateTime.now()).inHours / 24).ceil();
  }

  String buildCopyMessage() {
    final lines = <String>[
      '${actionType.label.toUpperCase()} - ${service.label}',
      'MAC: $macAddress',
    ];
    if (internationalId.trim().isNotEmpty) lines.add('ID STV: ${internationalId.trim()}');
    if (service.needsTwoIds && serviceId.trim().isNotEmpty) lines.add('ID dịch vụ: ${serviceId.trim()}');
    if (room.trim().isNotEmpty) lines.add('Phòng/Khách: ${room.trim()}');
    if (address.trim().isNotEmpty) lines.add('Địa chỉ: ${address.trim()}');
    if (expiryDays != null) lines.add('Hạn: $expiryDays ngày');
    if (note.trim().isNotEmpty) lines.add('Ghi chú: ${note.trim()}');
    return lines.join('\n');
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'macAddress': macAddress,
        'service': service.name,
        'actionType': actionType.name,
        'internationalId': internationalId,
        'serviceId': serviceId,
        'room': room,
        'address': address,
        'note': note,
        'latitude': latitude,
        'longitude': longitude,
        'expiryDays': expiryDays,
        'expiryAt': expiryAt?.toIso8601String(),
        'photoPaths': photoPaths,
        'installedAt': installedAt.toIso8601String(),
      };

  factory BoxInstallation.fromJson(Map<String, dynamic> j) => BoxInstallation(
        id: j['id'] as String? ?? DateTime.now().microsecondsSinceEpoch.toString(),
        macAddress: j['macAddress'] as String? ?? '',
        service: BoxServiceType.values.firstWhere(
          (e) => e.name == j['service'],
          orElse: () => BoxServiceType.international,
        ),
        actionType: InstallationActionType.values.firstWhere(
          (e) => e.name == j['actionType'],
          orElse: () => InstallationActionType.newInstall,
        ),
        internationalId: j['internationalId'] as String? ?? '',
        serviceId: j['serviceId'] as String? ?? '',
        room: j['room'] as String? ?? '',
        address: j['address'] as String? ?? '',
        note: j['note'] as String? ?? '',
        latitude: (j['latitude'] as num?)?.toDouble(),
        longitude: (j['longitude'] as num?)?.toDouble(),
        expiryDays: (j['expiryDays'] as num?)?.toInt(),
        expiryAt: j['expiryAt'] != null ? DateTime.tryParse(j['expiryAt'] as String) : null,
        photoPaths: (j['photoPaths'] as List<dynamic>?)?.map((e) => e.toString()).toList() ?? [],
        installedAt: j['installedAt'] != null
            ? (DateTime.tryParse(j['installedAt'] as String) ?? DateTime.now())
            : DateTime.now(),
      );
}
