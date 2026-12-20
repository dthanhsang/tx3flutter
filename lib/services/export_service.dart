import 'dart:convert';
import 'dart:io';
import 'package:excel/excel.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import '../models/commal_models.dart';

class ExportService {
  static Future<String> exportExcelAndShare({
    required List<BoxInstallation> installations,
    required List<WarehouseBox> warehouse,
  }) async {
    final excel = Excel.createExcel();
    final instSheet = excel['LapDat'];
    instSheet.appendRow([
      TextCellValue('MAC'),
      TextCellValue('Hành động'),
      TextCellValue('Dịch vụ'),
      TextCellValue('ID STV'),
      TextCellValue('ID Dịch vụ'),
      TextCellValue('Phòng / Khách'),
      TextCellValue('Địa chỉ'),
      TextCellValue('Số ngày hạn'),
      TextCellValue('Ghi chú'),
      TextCellValue('Ngày lắp'),
    ]);
    for (final i in installations) {
      instSheet.appendRow([
        TextCellValue(i.macAddress),
        TextCellValue(i.actionType.label),
        TextCellValue(i.service.label),
        TextCellValue(i.internationalId),
        TextCellValue(i.serviceId),
        TextCellValue(i.room),
        TextCellValue(i.address),
        TextCellValue(i.expiryDays?.toString() ?? ''),
        TextCellValue(i.note),
        TextCellValue(i.installedAt.toIso8601String()),
      ]);
    }

    final whSheet = excel['KhoBox'];
    whSheet.appendRow([
      TextCellValue('MAC'),
      TextCellValue('Dòng box'),
      TextCellValue('Nguồn'),
      TextCellValue('Trạng thái'),
      TextCellValue('Ghi chú'),
      TextCellValue('Ngày nhập'),
    ]);
    for (final b in warehouse) {
      whSheet.appendRow([
        TextCellValue(isPlaceholderMac(b.mac) ? 'Chưa gắn MAC' : b.mac),
        TextCellValue(b.model),
        TextCellValue(b.source),
        TextCellValue(b.status.label),
        TextCellValue(b.note),
        TextCellValue(b.importedAt.toIso8601String()),
      ]);
    }

    if (excel.tables.containsKey('Sheet1')) {
      excel.delete('Sheet1');
    }

    final bytes = excel.save();
    if (bytes == null) return 'Không tạo được file Excel';
    final dir = await getTemporaryDirectory();
    final file = File('${dir.path}/Commal_Tools_BaoCao_${DateTime.now().millisecondsSinceEpoch}.xlsx');
    await file.writeAsBytes(bytes, flush: true);
    await Share.shareXFiles([XFile(file.path)], text: 'Báo cáo Commal Tools (.xlsx)');
    return 'Đã xuất file Excel (${installations.length} lắp đặt, ${warehouse.length} kho)';
  }

  static Future<String> exportJsonBackupAndShare({
    required List<BoxInstallation> installations,
    required List<WarehouseBox> warehouse,
  }) async {
    final payload = {
      'app': 'Commal Tools',
      'exportedAt': DateTime.now().toIso8601String(),
      'installations': installations.map((e) => e.toJson()).toList(),
      'warehouse': warehouse.map((e) => e.toJson()).toList(),
    };
    final dir = await getTemporaryDirectory();
    final file = File('${dir.path}/Commal_Tools_Backup_${DateTime.now().millisecondsSinceEpoch}.json');
    await file.writeAsString(const JsonEncoder.withIndent('  ').convert(payload), flush: true);
    await Share.shareXFiles([XFile(file.path)], text: 'Sao lưu JSON Commal Tools');
    return 'Đã tạo & chia sẻ file sao lưu JSON';
  }
}
