import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:permission_handler/permission_handler.dart';

import 'code_list_store.dart';
import 'scan_config_page.dart';
import 'scan_feedback.dart';
import 'scan_input_store.dart';

/// 摄像头扫码页（黑箱内部）。
///
/// 对外由 scan_input.dart 的 openScanInput() 打开，确定后 pop 返回 List<String>。
/// - 扫码个数 = 1：扫到第一个即自动 pop 返回一行；
/// - 其它：点「确定」返回已扫的多行。
/// 黑白名单在扫码即时拦截，不再弹确认页。
class ScanPage extends StatefulWidget {
  const ScanPage({
    super.key,
    required this.store,
    required this.codeLists,
  });

  final ScanInputStore store;
  final CodeListStore codeLists;

  @override
  State<ScanPage> createState() => _ScanPageState();
}

class _ScanPageState extends State<ScanPage> {
  ScanInputStore get _cfg => widget.store;
  CodeListStore get _lists => widget.codeLists;

  MobileScannerController? _controller;
  bool _cameraOk = false;
  String? _cameraError;

  /// 摄像头是否已启动。
  ///
  /// 进页面**自动打开**（现场要抬手就能扫）；只有用户手动点右上角
  /// 「关闭摄像头（省电）」才会关，关了之后可以点按钮再开。
  bool _cameraRunning = false;
  bool _starting = false;

  final List<String> _codes = <String>[];
  bool _manualArmed = false;
  bool _paused = false;
  bool _cameraSuspended = false;
  bool _throttling = false;
  bool _torchOn = false;

  String? _hint;
  Timer? _hintTimer;

  /// 是否已经自动返回过（个数=1 时防止重复 pop）。
  bool _autoReturned = false;

  @override
  void initState() {
    super.initState();
    ScanFeedback.configure(
      sound: _cfg.soundEnabled,
      vibrate: _cfg.vibrateEnabled,
    );
    unawaited(ScanFeedback.warmUp());
    _initCamera();
  }

  Future<void> _initCamera() async {
    final status = await Permission.camera.request();
    if (!status.isGranted) {
      if (mounted) {
        setState(() => _cameraError =
            '相机权限未授权，无法扫码。\n请在系统设置 → 应用权限里允许「相机」。');
      }
      return;
    }
    // controller 必须先绑定到 MobileScanner 组件再 start，否则抛 controllerNotAttached。
    //
    // torchEnabled=false：**闪光灯默认关闭**（现场长时间扫码会烫手、刺眼、
    // 还费电）；需要照亮时点右上角手电筒图标临时打开。
    final ctl = MobileScannerController(
      autoStart: false,
      torchEnabled: false,
      detectionSpeed: DetectionSpeed.normal,
      facing: CameraFacing.back,
    );
    if (!mounted) {
      await ctl.dispose();
      return;
    }
    setState(() {
      _controller = ctl;
      _cameraOk = true;
      _torchOn = false;
      _manualArmed = _cfg.autoScan;
    });

    // 组件挂载后才能 start：进页面就开摄像头。
    WidgetsBinding.instance.addPostFrameCallback((_) => _startCamera());
  }

  /// 启动摄像头（画面 + 识别）。失败只提示，不影响手动输入码。
  Future<void> _startCamera() async {
    final ctl = _controller;
    if (ctl == null || _cameraRunning || _starting) return;
    setState(() => _starting = true);
    try {
      await ctl.start();
      if (!mounted) return;
      setState(() {
        _cameraRunning = true;
        _starting = false;
        _manualArmed = _cfg.autoScan;
      });
      _showHint('摄像头已打开');
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _starting = false;
        _cameraRunning = false;
        _cameraError = '摄像头启动失败：$e\n\n'
            '1. 检查相机是否被其它 App 占用\n'
            '2. 系统设置里确认相机权限已允许';
      });
    }
  }

  Future<void> _stopCamera() async {
    final ctl = _controller;
    if (ctl == null) return;
    try {
      await ctl.stop();
    } catch (e) {
      debugPrint('[扫码模块] 关闭摄像头失败（忽略）：$e');
    }
    if (!mounted) return;
    setState(() {
      _cameraRunning = false;
      _torchOn = false;
    });
    ScanFeedback.stopDuplicate();
  }

  @override
  void dispose() {
    _hintTimer?.cancel();
    ScanFeedback.dispose();
    _controller?.dispose();
    super.dispose();
  }

  void _showHint(String msg) {
    setState(() => _hint = msg);
    _hintTimer?.cancel();
    _hintTimer = Timer(const Duration(milliseconds: 1600), () {
      if (mounted) setState(() => _hint = null);
    });
  }

  void _onDetect(BarcodeCapture capture) {
    if (_paused || _cameraSuspended || _autoReturned) return;
    if (!_cfg.autoScan && !_manualArmed) return;
    if (_throttling) return;

    for (final barcode in capture.barcodes) {
      final raw = barcode.rawValue;
      if (raw == null || raw.trim().isEmpty) continue;
      _handleCode(raw);
      break;
    }
  }

  void _handleCode(String raw) {
    final transformed = _cfg.transform(raw);

    // 1) 前缀过滤
    if (!_cfg.passesFilter(raw) || transformed.isEmpty) {
      ScanFeedback.error();
      _showHint('「${_clip(raw)}」不符合前缀过滤（${_cfg.prefixFilter}…），已忽略');
      return;
    }

    // 2) 黑白名单即时拦截（黑名单优先）
    final reason = _lists.blockReasonFor(transformed);
    if (reason != null) {
      ScanFeedback.error();
      _showHint('「${_clip(transformed)}」被拦截：$reason');
      return;
    }

    // 3) 防止重复：低沉告警 + 一直震（码移开 1.5 秒自动停）
    if (_cfg.preventDuplicate && _codes.contains(transformed)) {
      ScanFeedback.duplicate();
      _showHint('重复扫码：${_clip(transformed)}（已扫过，不重复加入）');
      return;
    }

    // 4) 个数上限
    if (_cfg.scanCount > 0 && _codes.length >= _cfg.scanCount) {
      ScanFeedback.error();
      _showHint('已达扫码个数上限 ${_cfg.scanCount} 个（可在「配置」里调整）');
      return;
    }

    setState(() => _codes.add(transformed));
    ScanFeedback.success();

    // ★ 个数 = 1：扫到第一个立即自动返回一行数据，不弹确定。
    if (_cfg.scanCount == 1) {
      _autoReturned = true;
      Navigator.of(context).pop(List<String>.of(_codes));
      return;
    }

    if (_cfg.autoScan) {
      _throttling = true;
      Timer(Duration(milliseconds: _cfg.intervalMs), () => _throttling = false);
    } else {
      setState(() => _manualArmed = false);
    }
  }

  String _clip(String s, [int max = 24]) =>
      s.length <= max ? s : '${s.substring(0, max)}…';

  void _showCodeActions(int index) {
    final code = _codes[index];
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(
          code,
          style: const TextStyle(
              fontFamily: 'monospace', fontWeight: FontWeight.w600, fontSize: 15),
          textAlign: TextAlign.center,
        ),
        contentPadding: const EdgeInsets.symmetric(vertical: 8),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.content_copy),
              title: const Text('复制这条'),
              onTap: () {
                Clipboard.setData(ClipboardData(text: code));
                Navigator.of(ctx).pop();
                _showHint('已复制：${_clip(code)}');
              },
            ),
            ListTile(
              leading: const Icon(Icons.delete_outline),
              title: const Text('删除这条'),
              onTap: () {
                Navigator.of(ctx).pop();
                setState(() => _codes.removeAt(index));
              },
            ),
            ListTile(
              leading: const Icon(Icons.copy_all),
              title: Text('复制全部（${_codes.length} 条）'),
              onTap: () {
                Clipboard.setData(ClipboardData(text: _codes.join('\n')));
                Navigator.of(ctx).pop();
                _showHint('已复制全部 ${_codes.length} 条');
              },
            ),
            ListTile(
              leading: const Icon(Icons.delete_sweep),
              title: const Text('清空全部'),
              onTap: () {
                Navigator.of(ctx).pop();
                setState(_codes.clear);
                _showHint('已清空全部');
              },
            ),
          ],
        ),
      ),
    );
  }

  void _confirm() {
    if (_codes.isEmpty) {
      ScanFeedback.vibrate();
      _showHint('还没有扫到任何码');
      return;
    }
    Navigator.of(context).pop(List<String>.of(_codes));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;

    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black.withValues(alpha: 0.45),
        foregroundColor: Colors.white,
        title: Text(
          '扫码输入（已扫 ${_codes.length}'
          '${_cfg.scanCount > 0 ? ' / ${_cfg.scanCount}' : ''}）',
          style: const TextStyle(fontSize: 16),
        ),
        actions: [
          if (_cameraRunning)
            IconButton(
              tooltip: _torchOn ? '关闭补光灯' : '打开补光灯',
              icon: Icon(
                _torchOn ? Icons.flashlight_on : Icons.flashlight_off,
                color: _torchOn ? Colors.amberAccent : Colors.white54,
              ),
              onPressed: () async {
                try {
                  await _controller?.toggleTorch();
                } catch (_) {}
                if (mounted) setState(() => _torchOn = !_torchOn);
              },
            ),
          if (_cameraRunning)
            IconButton(
              tooltip: '关闭摄像头（省电）',
              icon: const Icon(Icons.videocam_off, color: Colors.white54),
              onPressed: _stopCamera,
            ),
        ],
      ),
      body: Stack(
        fit: StackFit.expand,
        children: [
          // 摄像头组件必须常驻（控制器要先 attach 才能 start），
          // 但没启动时画面是黑的，由下面的覆盖层挡住。
          if (_cameraOk && _controller != null)
            MobileScanner(
              controller: _controller,
              onDetect: _onDetect,
              errorBuilder: (ctx, err) => _CameraErrorView(
                message: '相机启动失败（$err）\n\n'
                    '1. 退出本页重新进入\n'
                    '2. 检查相机是否被其它 App 占用\n'
                    '3. 系统设置里确认相机权限已允许',
              ),
            )
          else if (_cameraError != null)
            _CameraErrorView(message: _cameraError!)
          else
            const Center(child: CircularProgressIndicator(color: Colors.white)),

          if (_cameraRunning)
            const Center(
              child: SizedBox(width: 260, height: 260, child: _Reticle()),
            ),

          if (!_cameraRunning && _starting)
            const Center(child: CircularProgressIndicator(color: Colors.white)),

          if (!_cameraRunning && !_starting && _cameraOk)
            _CameraOffPanel(
              starting: _starting,
              onStart: _startCamera,
            ),

          if (_hint != null)
            Positioned(
              top: 8,
              left: 16,
              right: 16,
              child: IgnorePointer(
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  decoration: BoxDecoration(
                    color: Colors.orange.withValues(alpha: 0.85),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Text(
                    _hint!,
                    style: const TextStyle(
                        color: Colors.white, fontSize: 13, height: 1.3),
                    textAlign: TextAlign.center,
                  ),
                ),
              ),
            ),

          Positioned(
            top: _hint != null ? 60 : 12,
            left: 16,
            right: 16,
            child: _ScannedListPanel(codes: _codes, onTap: _showCodeActions),
          ),

          if (_cameraRunning && !_cfg.autoScan && !_manualArmed)
            Positioned(
              bottom: 108,
              left: 0,
              right: 0,
              child: IgnorePointer(
                child: Center(
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 14, vertical: 6),
                    decoration: BoxDecoration(
                      color: Colors.black.withValues(alpha: 0.6),
                      borderRadius: BorderRadius.circular(20),
                    ),
                    child: const Text('点击下方「扫一扫」主动识别一次',
                        style: TextStyle(color: Colors.white70, fontSize: 13)),
                  ),
                ),
              ),
            ),
        ],
      ),
      bottomNavigationBar: SafeArea(
        child: Container(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
          decoration: const BoxDecoration(color: Colors.black),
          child: Row(
            children: [
              OutlinedButton.icon(
                icon: const Icon(Icons.tune, size: 18),
                label: const Text('配置'),
                style: OutlinedButton.styleFrom(
                  foregroundColor: Colors.white,
                  side: BorderSide(color: Colors.white.withValues(alpha: 0.4)),
                ),
                onPressed: () async {
                  final wasRunning = _cameraRunning;
                  setState(() {
                    _paused = true;
                    _cameraSuspended = true;
                  });
                  try {
                    await _controller?.stop();
                  } catch (e) {
                    debugPrint('[扫码模块] 暂停相机失败（忽略）：$e');
                  }
                  if (!mounted || !context.mounted) return;
                  await Navigator.of(context).push<void>(
                    MaterialPageRoute(
                      builder: (_) => ScanConfigPage(
                          store: _cfg, codeLists: _lists),
                    ),
                  );
                  if (!mounted) return;
                  ScanFeedback.configure(
                    sound: _cfg.soundEnabled,
                    vibrate: _cfg.vibrateEnabled,
                  );
                  setState(() {
                    _paused = false;
                    _cameraSuspended = false;
                    _cameraRunning = false;
                    _manualArmed = _cfg.autoScan;
                  });
                  // 从配置页回来：原来开着就继续开，原来关着就保持关。
                  if (wasRunning) await _startCamera();
                },
              ),
              const Spacer(),
              if (!_cameraRunning)
                FilledButton.icon(
                  icon: const Icon(Icons.videocam, size: 20),
                  label: Text(_starting ? '打开中…' : '打开摄像头'),
                  onPressed: _starting ? null : _startCamera,
                )
              else if (!_cfg.autoScan)
                FilledButton.icon(
                  icon: Icon(
                    _manualArmed
                        ? Icons.center_focus_strong
                        : Icons.qr_code_scanner,
                    size: 20,
                  ),
                  label: Text(_manualArmed ? '识别中…' : '扫一扫'),
                  onPressed: () => setState(() => _manualArmed = true),
                ),
              const Spacer(),
              FilledButton.icon(
                icon: const Icon(Icons.check, size: 20),
                label: Text(_codes.isEmpty ? '确定' : '确定(${_codes.length})'),
                style: FilledButton.styleFrom(
                  backgroundColor: _codes.isEmpty ? cs.outline : cs.primary,
                ),
                onPressed: _confirm,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// -------------------- 十字瞄准架 --------------------

class _Reticle extends StatelessWidget {
  const _Reticle();

  @override
  Widget build(BuildContext context) => CustomPaint(painter: _ReticlePainter());
}

class _ReticlePainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    final cx = w / 2;
    final cross = Paint()
      ..color = Colors.white.withValues(alpha: 0.55)
      ..strokeWidth = 1.5;
    canvas.drawLine(Offset(cx, h * 0.08), Offset(cx, h * 0.38), cross);
    canvas.drawLine(Offset(cx, h * 0.62), Offset(cx, h * 0.92), cross);
    canvas.drawLine(Offset(w * 0.08, h / 2), Offset(w * 0.38, h / 2), cross);
    canvas.drawLine(Offset(w * 0.62, h / 2), Offset(w * 0.92, h / 2), cross);
    canvas.drawCircle(Offset(cx, h / 2), 2.5, Paint()..color = Colors.white);

    const len = 26.0;
    final corners = Paint()
      ..color = Colors.white.withValues(alpha: 0.9)
      ..strokeWidth = 3
      ..strokeCap = StrokeCap.round;
    canvas.drawLine(const Offset(0, 0), Offset(len, 0), corners);
    canvas.drawLine(const Offset(0, 0), Offset(0, len), corners);
    canvas.drawLine(Offset(w, 0), Offset(w - len, 0), corners);
    canvas.drawLine(Offset(w, 0), Offset(w, len), corners);
    canvas.drawLine(Offset(0, h), Offset(len, h), corners);
    canvas.drawLine(Offset(0, h), Offset(0, h - len), corners);
    canvas.drawLine(Offset(w, h), Offset(w - len, h), corners);
    canvas.drawLine(Offset(w, h), Offset(w, h - len), corners);
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

/// 摄像头被手动关掉后的占位面板：点按钮重新打开。
///
/// 正常进页面摄像头是自动开的，这里只在你点了「关闭摄像头（省电）」之后出现。
class _CameraOffPanel extends StatelessWidget {
  const _CameraOffPanel({required this.starting, required this.onStart});

  final bool starting;
  final Future<void> Function() onStart;

  @override
  Widget build(BuildContext context) {
    return Container(
      color: Colors.black,
      padding: const EdgeInsets.all(28),
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.videocam_off_outlined,
                size: 64, color: Colors.white24),
            const SizedBox(height: 16),
            const Text(
              '摄像头已关闭',
              style: TextStyle(
                  color: Colors.white, fontSize: 18, fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 8),
            const Text(
              '刚才用右上角「关闭摄像头」把它关了（省电）。\n'
              '要扫码时点下面的按钮重新打开。',
              textAlign: TextAlign.center,
              style: TextStyle(color: Colors.white54, fontSize: 13, height: 1.6),
            ),
            const SizedBox(height: 22),
            FilledButton.icon(
              icon: const Icon(Icons.videocam, size: 20),
              label: Text(starting ? '正在打开…' : '打开摄像头'),
              onPressed: starting ? null : () => onStart(),
            ),
            const SizedBox(height: 14),
            const Text(
              '闪光灯默认关闭，扫码页右上角的手电筒图标可临时打开',
              textAlign: TextAlign.center,
              style: TextStyle(color: Colors.white38, fontSize: 12, height: 1.5),
            ),
          ],
        ),
      ),
    );
  }
}

class _CameraErrorView extends StatelessWidget {
  const _CameraErrorView({required this.message});
  final String message;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.no_photography, size: 56, color: Colors.white38),
            const SizedBox(height: 16),
            Text(message,
                textAlign: TextAlign.center,
                style: const TextStyle(color: Colors.white70, height: 1.5)),
          ],
        ),
      ),
    );
  }
}

class _ScannedListPanel extends StatelessWidget {
  const _ScannedListPanel({required this.codes, required this.onTap});
  final List<String> codes;
  final void Function(int index) onTap;

  @override
  Widget build(BuildContext context) {
    if (codes.isEmpty) {
      return Align(
        alignment: Alignment.topCenter,
        child: IgnorePointer(
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            decoration: BoxDecoration(
              color: Colors.black.withValues(alpha: 0.45),
              borderRadius: BorderRadius.circular(10),
            ),
            child: const Text(
              '二维码 / 条码对准中央十字架\n扫到的码会显示在这里（一行一条）',
              textAlign: TextAlign.center,
              style: TextStyle(color: Colors.white70, fontSize: 13, height: 1.5),
            ),
          ),
        ),
      );
    }
    return Container(
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.55),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
            child: Text('已扫 ${codes.length} 个（长按某条可复制 / 删除）',
                style: const TextStyle(color: Colors.white60, fontSize: 12)),
          ),
          ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 240),
            child: ListView.builder(
              shrinkWrap: true,
              padding: const EdgeInsets.only(bottom: 6),
              itemExtent: 40,
              itemCount: codes.length,
              itemBuilder: (ctx, i) {
                return InkWell(
                  onTap: () => onTap(i),
                  onLongPress: () => onTap(i),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    child: Row(
                      children: [
                        Text('${i + 1}',
                            style: TextStyle(
                                color: Colors.white.withValues(alpha: 0.5),
                                fontSize: 12)),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            codes[i],
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                                color: Colors.white,
                                fontFamily: 'monospace',
                                fontSize: 14,
                                letterSpacing: 1),
                          ),
                        ),
                        const Icon(Icons.more_vert,
                            size: 16, color: Colors.white38),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}
