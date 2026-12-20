import 'dart:io';
import 'package:camera/camera.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';
import '../services/mac_ocr_service.dart';

/// Màn hình mở camera quét MAC trực tiếp realtime (không cần bấm chụp ảnh).
class LiveMacScannerScreen extends StatefulWidget {
  const LiveMacScannerScreen({super.key});

  @override
  State<LiveMacScannerScreen> createState() => _LiveMacScannerScreenState();
}

class _LiveMacScannerScreenState extends State<LiveMacScannerScreen> {
  CameraController? _controller;
  final TextRecognizer _recognizer = TextRecognizer();
  bool _isProcessing = false;
  bool _found = false;
  bool _flashOn = false;
  String _status = 'Đưa mã MAC vào khung hình…';
  DateTime _lastScan = DateTime.fromMillisecondsSinceEpoch(0);
  CameraDescription? _camera;

  @override
  void initState() {
    super.initState();
    _initCamera();
  }

  Future<void> _initCamera() async {
    try {
      final cams = await availableCameras();
      if (cams.isEmpty) {
        if (mounted) setState(() => _status = 'Không tìm thấy camera');
        return;
      }
      _camera = cams.firstWhere(
        (c) => c.lensDirection == CameraLensDirection.back,
        orElse: () => cams.first,
      );
      final ctrl = CameraController(
        _camera!,
        ResolutionPreset.medium,
        enableAudio: false,
        imageFormatGroup: Platform.isAndroid ? ImageFormatGroup.nv21 : ImageFormatGroup.bgra8888,
      );
      await ctrl.initialize();
      if (!mounted) {
        await ctrl.dispose();
        return;
      }
      _controller = ctrl;
      setState(() {});
      await ctrl.startImageStream(_processFrame);
    } catch (e) {
      if (mounted) setState(() => _status = 'Lỗi mở camera: $e');
    }
  }

  Future<void> _processFrame(CameraImage image) async {
    if (_isProcessing || _found) return;
    final now = DateTime.now();
    if (now.difference(_lastScan).inMilliseconds < 450) return;
    _lastScan = now;
    _isProcessing = true;

    try {
      final inputImage = _toInputImage(image);
      if (inputImage == null) return;
      final recognized = await _recognizer.processImage(inputImage);
      final mac = _extractMac(recognized.text);
      if (mac != null && mounted && !_found) {
        _found = true;
        HapticFeedback.mediumImpact();
        setState(() => _status = 'Đã nhận diện: $mac');
        await _controller?.stopImageStream();
        if (mounted) Navigator.pop(context, mac);
      }
    } catch (_) {
      // Bỏ qua lỗi frame đơn lẻ để không dừng luồng quét
    } finally {
      _isProcessing = false;
    }
  }

  String? _extractMac(String raw) {
    final upper = raw.toUpperCase();
    final delim = RegExp(r'\b([0-9A-F]{2}[:\-]){5}[0-9A-F]{2}\b').firstMatch(upper);
    if (delim != null) return delim.group(0)!.replaceAll('-', ':');
    final compact = RegExp(r'(?:MAC|ADDR|ID)?\s*[:\-]?\s*([0-9A-F]{12})\b').firstMatch(upper.replaceAll(' ', ''));
    if (compact != null) {
      final hex = compact.group(1)!;
      return List.generate(6, (i) => hex.substring(i * 2, i * 2 + 2)).join(':');
    }
    return null;
  }

  InputImage? _toInputImage(CameraImage image) {
    if (_camera == null) return null;
    final rotation = InputImageRotationValue.fromRawValue(_camera!.sensorOrientation) ?? InputImageRotation.rotation0deg;
    final format = InputImageFormatValue.fromRawValue(image.format.raw);
    if (format == null) return null;
    if (image.planes.isEmpty) return null;

    final WriteBuffer allBytes = WriteBuffer();
    for (final plane in image.planes) {
      allBytes.putUint8List(plane.bytes);
    }
    final bytes = allBytes.done().buffer.asUint8List();

    return InputImage.fromBytes(
      bytes: bytes,
      metadata: InputImageMetadata(
        size: Size(image.width.toDouble(), image.height.toDouble()),
        rotation: rotation,
        format: format,
        bytesPerRow: image.planes.first.bytesPerRow,
      ),
    );
  }

  Future<void> _toggleFlash() async {
    final ctrl = _controller;
    if (ctrl == null) return;
    _flashOn = !_flashOn;
    try {
      await ctrl.setFlashMode(_flashOn ? FlashMode.torch : FlashMode.off);
      setState(() {});
    } catch (_) {}
  }

  Future<void> _pickFromGallery() async {
    try {
      await _controller?.stopImageStream();
    } catch (_) {}
    final mac = await MacOcrService.scanFromGallery();
    if (!mounted) return;
    if (mac != null && mac.isNotEmpty) {
      Navigator.pop(context, mac);
    } else {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Không tìm thấy mã MAC trong ảnh')));
      try {
        await _controller?.startImageStream(_processFrame);
      } catch (_) {}
    }
  }

  @override
  void dispose() {
    _controller?.dispose();
    _recognizer.close();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ctrl = _controller;
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        title: const Text('Quét MAC trực tiếp'),
        actions: [
          IconButton(
            onPressed: _toggleFlash,
            icon: Icon(_flashOn ? Icons.flash_on_rounded : Icons.flash_off_rounded),
          ),
          IconButton(
            onPressed: _pickFromGallery,
            tooltip: 'Chọn ảnh từ thư viện',
            icon: const Icon(Icons.photo_library_outlined),
          ),
        ],
      ),
      body: Stack(
        fit: StackFit.expand,
        children: [
          if (ctrl != null && ctrl.value.isInitialized)
            CameraPreview(ctrl)
          else
            const Center(child: CircularProgressIndicator(color: Colors.white)),
          // Khung căn vùng quét MAC
          Center(
            child: Container(
              width: MediaQuery.of(context).size.width * 0.84,
              height: 120,
              decoration: BoxDecoration(
                border: Border.all(color: Colors.greenAccent, width: 2.5),
                borderRadius: BorderRadius.circular(14),
              ),
            ),
          ),
          Positioned(
            left: 20,
            right: 20,
            bottom: 36,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              decoration: BoxDecoration(
                color: Colors.black.withOpacity(0.68),
                borderRadius: BorderRadius.circular(14),
              ),
              child: Text(
                _status,
                textAlign: TextAlign.center,
                style: const TextStyle(color: Colors.white, fontSize: 13.5, fontWeight: FontWeight.w500),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
