import 'package:flutter/material.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:permission_handler/permission_handler.dart';

/// 二维码扫码页：调用相机识别二维码/条码，识别到内容后返回给调用方。
/// 参考：批量OTA 分支 lib/ui/camera_scan_page.dart（mobile_scanner）。
/// 与自定义按键的「二维码导入」配合：扫码拿到 fast_cmds 文本 → 解析导入。
class QrScanPage extends StatefulWidget {
  const QrScanPage({super.key});

  @override
  State<QrScanPage> createState() => _QrScanPageState();
}

class _QrScanPageState extends State<QrScanPage> {
  MobileScannerController? _controller;
  String? _error;
  bool _done = false;

  @override
  void initState() {
    super.initState();
    _requestCamera();
  }

  Future<void> _requestCamera() async {
    final st = await Permission.camera.request();
    if (!mounted) return;
    if (!st.isGranted) {
      setState(() => _error = '需要相机权限才能扫码，请在系统设置里允许');
      return;
    }
    setState(() {
      _controller = MobileScannerController(
        autoStart: true,
        torchEnabled: false,
        detectionSpeed: DetectionSpeed.normal,
        facing: CameraFacing.back,
      );
    });
  }

  @override
  void dispose() {
    _controller?.dispose();
    super.dispose();
  }

  void _onDetect(BarcodeCapture capture) {
    if (_done) return;
    final barcodes = capture.barcodes;
    for (final bc in barcodes) {
      final raw = bc.rawValue;
      if (raw != null && raw.trim().isNotEmpty) {
        _done = true;
        Navigator.of(context).pop(raw.trim());
        return;
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('扫描二维码导入'),
        backgroundColor: const Color(0xFFF57C00),
        foregroundColor: Colors.white,
        actions: [
          IconButton(
            tooltip: '手电筒',
            icon: const Icon(Icons.flashlight_on),
            onPressed: () => _controller?.toggleTorch(),
          ),
        ],
      ),
      body: Stack(
        children: [
          if (_error == null && _controller != null)
            MobileScanner(controller: _controller!, onDetect: _onDetect)
          else if (_error != null)
            Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Text(
                  _error!,
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: Colors.redAccent, fontSize: 15),
                ),
              ),
            )
          else
            const Center(child: CircularProgressIndicator()),
          // 瞄准框（纯装饰）
          Center(
            child: IgnorePointer(
              child: Container(
                width: 260,
                height: 260,
                decoration: BoxDecoration(
                  border: Border.all(color: Colors.greenAccent, width: 2),
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
            ),
          ),
          const Positioned(
            bottom: 24,
            left: 0,
            right: 0,
            child: Center(
              child: Text(
                '将二维码对准框内即可自动识别',
                style: TextStyle(
                    color: Colors.white,
                    fontSize: 14,
                    backgroundColor: Colors.black54),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
