import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';
import 'package:image_picker/image_picker.dart';
import '../models/commal_models.dart';

class MacOcrService {
  static final _picker = ImagePicker();
  static final _delimited = RegExp(r'\b(?:[0-9A-F]{2}[:\-]){5}[0-9A-F]{2}\b');
  static final _compact = RegExp(r'\b([0-9A-F]{12})\b');

  static String? extractMac(String raw) {
    final upper = raw.toUpperCase();
    final d = _delimited.firstMatch(upper);
    if (d != null) return d.group(0)!.replaceAll('-', ':');
    final c = _compact.firstMatch(upper);
    if (c != null) return normalizeMac(c.group(1)!);
    return null;
  }

  static Future<(String? path, String? mac)> pickAndExtractMac({required ImageSource source}) async {
    final file = await _picker.pickImage(source: source, imageQuality: 85, maxWidth: 1600);
    if (file == null) return (null, null);
    final mac = await extractMacFromFile(file.path);
    return (file.path, mac);
  }

  static Future<String?> extractMacFromFile(String path) async {
    final recognizer = TextRecognizer(script: TextRecognitionScript.latin);
    try {
      final input = InputImage.fromFilePath(path);
      final text = await recognizer.processImage(input);
      return extractMac(text.text);
    } catch (_) {
      return null;
    } finally {
      await recognizer.close();
    }
  }

  static Future<String?> scanFromGallery() async {
    final (_, mac) = await pickAndExtractMac(source: ImageSource.gallery);
    return mac;
  }

  static Future<String?> pickPhotoPath({required ImageSource source}) async {
    final file = await _picker.pickImage(source: source, imageQuality: 80, maxWidth: 1600);
    return file?.path;
  }
}
