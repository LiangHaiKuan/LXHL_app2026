import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_blue_plus/flutter_blue_plus.dart';
import 'package:permission_handler/permission_handler.dart';

import '../common/debug/log_bus.dart';

/// 「蓝牙格式化」的执行结果。
class BleFormatResult {
  const BleFormatResult({
    required this.ok,
    required this.message,
    this.mac = '',
    this.name = '',
    this.replyHex = '',
    this.elapsedMs = 0,
    this.waitedReply = true,
  });

  /// 是否收到「格式化完成」回包（不等回包时只要下发成功就为 true）。
  final bool ok;

  /// 本次有没有真的等回包。false = 发完就走，ok 只代表「指令已发出」。
  final bool waitedReply;

  /// 给人看的一句话结论（成功/失败原因）。
  final String message;

  /// 实际连上的设备地址。
  final String mac;

  /// 实际连上的设备名。
  final String name;

  /// 收到的回包（带空格的 HEX），超时则为空。
  final String replyHex;

  final int elapsedMs;

  @override
  String toString() =>
      'BleFormatResult(ok=$ok, mac=$mac, reply=$replyHex, $message)';
}

/// 扫描到的候选设备（按信号从强到弱排）。
class BleCandidate {
  const BleCandidate({required this.mac, required this.name, required this.rssi});

  final String mac;
  final String name;
  final int rssi;
}

/// 蓝牙格式化（现场协议 `BLCFG1`）。
///
/// 现场流程（跟「批量蓝牙指令下发」里那条协议一一对应）：
///
/// ```
/// BLCFG1
/// SVC=6e400001-b5a3-f393-e0a9-e50e24dcca9e
/// WR =6e400002-b5a3-f393-e0a9-e50e24dcca9e
/// NTF=6e400003-b5a3-f393-e0a9-e50e24dcca9e
/// CMD=hex|FF55AA0014|1|FF55AA001401|0||65000|400|格式化
/// ```
///
/// 解读：
///   · **蓝牙名 = 这台设备的 SM 码**（每台都不一样），所以按 SM 码扫，
///     一批 20 台同时通电也不会连错隔壁那台；
///   · 发 `FF55AA0014`，等回包包含 `FF55AA001401`，超时 65 秒
///     （设备要花约 60 秒完成格式化并重启，重启完才回这条）。
///
/// 判定：
///   · `waitReply = true`（默认，勾选「等待回包」）：**超时内收到
///     FF55AA001401 = 成功**，拿不到算失败。设备重启会断链，断开本身
///     不算失败（回包已经拿到了）。
///   · `waitReply = false`（不勾选）：下令即通过，不断链不等待，
///     单台可省 60s+，20 台批量时非常明显。代价是「格式化到底成没成」
///     不再由这一步确认。
class BleFormatter {
  BleFormatter._();

  static const String serviceUuid = '6e400001-b5a3-f393-e0a9-e50e24dcca9e';
  static const String writeUuid = '6e400002-b5a3-f393-e0a9-e50e24dcca9e';
  static const String notifyUuid = '6e400003-b5a3-f393-e0a9-e50e24dcca9e';

  /// 格式化指令（HEX）。
  static const String defaultCommandHex = 'FF55AA0014';

  /// 格式化完成回包（HEX）。
  static const String defaultReplyHex = 'FF55AA001401';

  /// 连接超时（秒）。
  static const int connectTimeoutSeconds = 15;

  /// 扫描到目标后多等一会儿，确认不是同名干扰（秒）。
  static const int collectSeconds = 2;

  /// 按「蓝牙名」扫一台设备并完成格式化。**永不抛异常**，失败都折进返回值。
  ///
  /// [targetName] 就是这台设备的 **SM 码**：现场每一台的蓝牙名都不一样，
  /// 蓝牙名 = SM 码，所以按 SM 码扫就一定不会连错隔壁那台。
  static Future<BleFormatResult> format({
    required String targetName,
    int scanTimeoutSeconds = 20,
    int timeoutSeconds = 65,
    bool waitReply = true,
    String commandHex = defaultCommandHex,
    String expectReplyHex = defaultReplyHex,
    void Function(String message)? onLog,
  }) async {
    final sw = Stopwatch()..start();
    void log(String m) {
      L.i('BLE', m);
      onLog?.call(m);
    }

    final target = targetName.trim().toUpperCase();
    if (target.isEmpty) {
      return BleFormatResult(
        ok: false,
        message: '没给目标设备名（应该是 SM 码）',
        elapsedMs: sw.elapsedMilliseconds,
      );
    }

    final wantCommand = parseHex(commandHex);
    if (wantCommand == null || wantCommand.isEmpty) {
      return BleFormatResult(
        ok: false,
        message: '格式化指令不是合法的 16 进制：$commandHex',
        elapsedMs: sw.elapsedMilliseconds,
      );
    }
    final wantReply = compactHex(parseHex(expectReplyHex) ?? Uint8List(0));
    if (wantReply.isEmpty) {
      return BleFormatResult(
        ok: false,
        message: '回包比对串不是合法的 16 进制：$expectReplyHex',
        elapsedMs: sw.elapsedMilliseconds,
      );
    }

    // ---- 0. 权限 + 蓝牙开关 ----
    final perm = await ensurePermissions(log: log);
    if (perm != null) {
      return BleFormatResult(
        ok: false,
        message: perm,
        elapsedMs: sw.elapsedMilliseconds,
      );
    }

    // ---- 1. 扫描定位 ----
    BluetoothDevice? device;
    StreamSubscription<List<ScanResult>>? scanSub;
    try {
      await FlutterBluePlus.stopScan();
      await Future<void>.delayed(const Duration(milliseconds: 150));

      final byMac = <String, ScanResult>{};
      scanSub = FlutterBluePlus.onScanResults.listen((results) {
        for (final r in results) {
          // 蓝牙名 = SM 码，名字对上了就是这一台。
          final n = r.device.platformName.trim().toUpperCase();
          if (n == target) byMac[r.device.remoteId.str] = r;
        }
      });

      log('开始扫描「$targetName」，最多 ${scanTimeoutSeconds}s');
      await FlutterBluePlus.startScan(
        timeout: Duration(seconds: scanTimeoutSeconds),
        continuousUpdates: true,
        continuousDivisor: 1,
        androidScanMode: AndroidScanMode.lowLatency,
      );

      // 名字已经在过滤里做掉了，这里只是给广播一点时间。
      final waitUntil = DateTime.now().add(Duration(seconds: collectSeconds));
      while (DateTime.now().isBefore(waitUntil)) {
        await Future<void>.delayed(const Duration(milliseconds: 200));
        if (byMac.isNotEmpty) break;
      }
      // 已经命中了再多等一会儿，防「同名但换了 MAC」的抖动。
      if (byMac.isNotEmpty) {
        await Future<void>.delayed(const Duration(milliseconds: 600));
      } else {
        while (DateTime.now().isBefore(waitUntil.add(
            Duration(seconds: scanTimeoutSeconds - collectSeconds)))) {
          await Future<void>.delayed(const Duration(milliseconds: 200));
          if (byMac.isNotEmpty) break;
        }
      }

      await FlutterBluePlus.stopScan();
      await scanSub.cancel();
      scanSub = null;

      if (byMac.isEmpty) {
        log('扫描超时：${scanTimeoutSeconds}s 内没发现「$targetName」');
        return BleFormatResult(
          ok: false,
          message: '${scanTimeoutSeconds}s 内没扫到蓝牙名为「$targetName」的设备。\n'
              '→ 确认这台设备已上电、蓝牙名就是 SM 码、离手机不超过 1 米、手机蓝牙已打开。',
          elapsedMs: sw.elapsedMilliseconds,
        );
      }

      final cands = byMac.values
          .map((r) => BleCandidate(
                mac: r.device.remoteId.str,
                name: r.device.platformName.trim(),
                rssi: r.rssi,
              ))
          .toList()
        ..sort((a, b) => b.rssi.compareTo(a.rssi));

      log('命中 ${cands.length} 个 MAC：'
          '${cands.map((c) => '${c.mac}(${c.rssi}dBm)').join(' / ')}');

      final picked = cands.first;
      device = BluetoothDevice.fromId(picked.mac);
      log('连「$targetName」：${picked.mac} ${picked.rssi}dBm');
    } catch (e) {
      await scanSub?.cancel();
      try {
        await FlutterBluePlus.stopScan();
      } catch (_) {}
      return BleFormatResult(
        ok: false,
        message: '扫描异常：$e',
        elapsedMs: sw.elapsedMilliseconds,
      );
    }

    // 到这里 device 一定已在 try 里赋值（没赋上就已经 return 了）。
    final dev = device;
    final devMac = dev.remoteId.str;
    final devName = dev.platformName;

    // ---- 2. 连接 ----
    StreamSubscription<List<int>>? notifySub;
    StreamSubscription<BluetoothConnectionState>? connSub;
    final rx = <int>[];
    var replied = false;

    try {
      log('连接 $devMac …');
      await dev.connect(
        timeout: const Duration(seconds: connectTimeoutSeconds),
        autoConnect: false,
      );
      log('已连接 $devMac');

      // ---- 3. 发现服务 ----
      await dev.discoverServices();
      final svc = _findService(dev);
      if (svc == null) {
        final list = dev.servicesList.map((s) => s.uuid.str).join(', ');
        return BleFormatResult(
          ok: false,
          mac: devMac,
          name: devName,
          message: '设备上没有服务 $serviceUuid。\n实际服务：${list.isEmpty ? '（空）' : list}',
          elapsedMs: sw.elapsedMilliseconds,
        );
      }

      final writeChar = _findChar(svc, writeUuid);
      final notifyChar = _findChar(svc, notifyUuid);
      if (writeChar == null) {
        return BleFormatResult(
          ok: false,
          mac: devMac,
          name: devName,
          message: '服务 $serviceUuid 下没有写入特征 $writeUuid',
          elapsedMs: sw.elapsedMilliseconds,
        );
      }
      if (notifyChar == null && waitReply) {
        return BleFormatResult(
          ok: false,
          mac: devMac,
          name: devName,
          message: '服务 $serviceUuid 下没有通知特征 $notifyUuid，收不到格式化回包\n'
              '→ 不想等回包的话，把「等待格式化回包」的勾去掉再跑。',
          elapsedMs: sw.elapsedMilliseconds,
        );
      }
      log('特征就位：写=${writeChar.uuid.str} '
          '通知=${notifyChar?.uuid.str ?? '（不需要）'}');

      // ---- 4. 订阅通知（只在要等回包时做）----
      if (waitReply && notifyChar != null) {
        await notifyChar.setNotifyValue(true);
        notifySub = notifyChar.onValueReceived.listen((data) {
          if (data.isEmpty) return;
          rx.addAll(data);
          final hex = compactHex(rx);
          L.d('BLE', '收包 ${data.length}B：${spacedHex(data)}');
          if (!replied && hex.contains(wantReply)) {
            replied = true;
          }
        });
        // onValueReceived 是 BehaviorSubject，订阅瞬间会回放上一包旧数据，
        // 丢掉它，避免把上次的残留当成本次结果。
        await Future<void>.delayed(const Duration(milliseconds: 80));
        rx.clear();
        log('已订阅通知，准备下发格式化指令');
      }

      // ---- 5. 下发 ----
      final sendHex = spacedHex(wantCommand);
      log('下发格式化指令：$sendHex');
      final wrote = await _write(writeChar, wantCommand);
      if (!wrote) {
        return BleFormatResult(
          ok: false,
          mac: devMac,
          name: devName,
          message: '写入格式化指令失败（设备可能已断开）',
          elapsedMs: sw.elapsedMilliseconds,
        );
      }

      // ---- 6. 等回包（勾选时）/ 发完即走（不勾选）----
      if (!waitReply) {
        // 写操作本身已经带响应返回，指令确认到了对端；留一点时间让它收完包再断。
        await Future<void>.delayed(const Duration(milliseconds: 400));
        log('未勾选「等待回包」，指令已下发，直接进下一台'
            '（用时 ${sw.elapsedMilliseconds}ms）');
        return BleFormatResult(
          ok: true,
          mac: devMac,
          name: devName,
          message: '已下发格式化指令 $sendHex（不等回包，直接下一台）',
          elapsedMs: sw.elapsedMilliseconds,
          waitedReply: false,
        );
      }

      connSub = dev.connectionState.listen((state) {
        if (state == BluetoothConnectionState.disconnected && !replied) {
          L.w('BLE', '等待回包期间连接断开（设备重启属正常，但还没收到回包）');
        }
      });

      log('等格式化完成回包，最多 ${timeoutSeconds}s（设备约 60s 完成并重启）');
      // 注意：**不因为断链提前判失败**。
      // 设备格式化完会重启，BLE 断开是正常现象；回包可能在断开前一瞬发出，
      // 监听器会先收到通知再收到 disconnect 事件。所以这里只按协议的
      // timeoutSeconds 等满，拿不到回包才算失败。
      var tick = 0;
      while (!replied && tick < timeoutSeconds) {
        await Future<void>.delayed(const Duration(seconds: 1));
        tick++;
        if (tick == 10 || tick == 30 || tick == 50) {
          log('已等 ${tick}s，仍在等回包…');
        }
      }

      if (replied) {
        final replyHex = spacedHex(rx);
        log('收到格式化完成回包：$replyHex（用时 ${sw.elapsedMilliseconds}ms）');
        return BleFormatResult(
          ok: true,
          mac: devMac,
          name: devName,
          replyHex: replyHex,
          message: '格式化完成，已收到回包 $wantReply',
          elapsedMs: sw.elapsedMilliseconds,
        );
      }

      final seen = spacedHex(rx);
      log('超时：${timeoutSeconds}s 内没收到 $expectReplyHex'
          '${seen.isEmpty ? '' : '，收到过：$seen'}');
      return BleFormatResult(
        ok: false,
        mac: devMac,
        name: devName,
        replyHex: seen,
        message: '等了 ${timeoutSeconds}s 没收到格式化完成回包'
            '${seen.isEmpty ? '（一包数据都没收到）' : '，收到过：$seen'}\n'
            '→ 设备可能没收到指令、格式化失败，或重启后没回包。',
        elapsedMs: sw.elapsedMilliseconds,
      );
    } catch (e) {
      log('异常：$e');
      return BleFormatResult(
        ok: false,
        mac: devMac,
        name: devName,
        replyHex: spacedHex(rx),
        message: '$e',
        elapsedMs: sw.elapsedMilliseconds,
      );
    } finally {
      // ---- 7. 收尾：静默关通知 + 断开，失败不影响结论 ----
      try {
        await notifySub?.cancel();
      } catch (_) {}
      try {
        await connSub?.cancel();
      } catch (_) {}
      try {
        final svc = _findService(dev);
        final ch = svc == null ? null : _findChar(svc, notifyUuid);
        if (ch != null && await _isConnected(dev)) {
          await ch.setNotifyValue(false).timeout(const Duration(seconds: 3));
        }
      } catch (_) {}
      try {
        if (await _isConnected(dev)) {
          await dev.disconnect().timeout(const Duration(seconds: 5));
        }
      } catch (_) {}
    }
  }

  /// 请求蓝牙权限 / 检查蓝牙开关。返回 null = 可以继续，否则是失败原因。
  static Future<String?> ensurePermissions({
    void Function(String message)? log,
  }) async {
    try {
      // Android 12+ 走 SCAN/CONNECT；11 及以下这两个在系统层面恒为允许，
      // 真正需要的是定位权限（已在 manifest 里带 maxSdkVersion=30）。
      final scan = await Permission.bluetoothScan.request();
      final conn = await Permission.bluetoothConnect.request();
      if (!scan.isGranted || !conn.isGranted) {
        final denied = !scan.isGranted ? '附近设备（蓝牙扫描）' : '附近设备（蓝牙连接）';
        log?.call('权限被拒：$denied');
        return '缺少蓝牙权限「$denied」。\n'
            '→ 到「设置 → 应用 → 权限 → 附近的设备」里手动允许，再重试。';
      }
    } catch (e) {
      // 某些系统上权限 API 会抛，别让权限本身把流程打断。
      log?.call('权限检查异常（继续尝试）：$e');
    }

    // Android 11 及以下扫 BLE 还需要定位权限（manifest 里带 maxSdkVersion=30）；
    // 12+ 系统不会弹这一项，拒了也不影响，所以只记一笔不阻断。
    try {
      if (!await Permission.locationWhenInUse.isGranted) {
        final s = await Permission.locationWhenInUse.request();
        if (!s.isGranted) {
          log?.call('定位权限未授予（Android 11 及以下会影响扫描）');
        }
      }
    } catch (_) {}

    try {
      final state = await FlutterBluePlus.adapterState
          .firstWhere((s) => s != BluetoothAdapterState.unknown)
          .timeout(const Duration(seconds: 4));
      if (state == BluetoothAdapterState.off) {
        return '手机蓝牙没有打开。\n→ 打开蓝牙后重试（部分机型还要允许「可被发现」）。';
      }
    } catch (e) {
      log?.call('读蓝牙开关状态失败（继续尝试）：$e');
    }
    return null;
  }

  static Future<bool> _isConnected(BluetoothDevice dev) async {
    try {
      return dev.isConnected;
    } catch (_) {
      return false;
    }
  }

  static Future<bool> _write(
      BluetoothCharacteristic ch, List<int> bytes) async {
    try {
      await ch.write(bytes, withoutResponse: false);
      return true;
    } catch (e) {
      L.d('BLE', '带响应写入失败，降级为无响应写入：$e');
      try {
        await ch.write(bytes, withoutResponse: true);
        return true;
      } catch (e2) {
        L.w('BLE', '无响应写入也失败：$e2');
        return false;
      }
    }
  }

  static BluetoothService? _findService(BluetoothDevice dev) {
    final want = normUuid(serviceUuid);
    for (final s in dev.servicesList) {
      if (normUuid(s.uuid.str) == want) return s;
    }
    return null;
  }

  static BluetoothCharacteristic? _findChar(
      BluetoothService svc, String uuid) {
    final want = normUuid(uuid);
    for (final c in svc.characteristics) {
      if (normUuid(c.uuid.str) == want) return c;
    }
    return null;
  }
}

// ---------------------------------------------------------------- 编解码

/// UUID 归一化：`FFF0` / 完整 128 位都当成同一个。
String normUuid(String raw) {
  var s = raw.trim().toLowerCase();
  if (s.isEmpty) return '';
  s = s.replaceAll(RegExp(r'[^0-9a-f]'), '');
  if (s.length == 4) return '0000$s-0000-1000-8000-00805f9b34fb';
  if (s.length == 8) return '$s-0000-1000-8000-00805f9b34fb';
  if (s.length == 32) {
    return '${s.substring(0, 8)}-${s.substring(8, 12)}-${s.substring(12, 16)}'
        '-${s.substring(16, 20)}-${s.substring(20)}';
  }
  return raw.trim().toLowerCase();
}

/// MAC 归一化：`aabbccddeeff` / `AA-BB-...` → `AA:BB:CC:DD:EE:FF`。
String normalizeMac(String raw) {
  var s = raw.trim().toUpperCase().replaceAll('-', ':');
  final plain = s.replaceAll(RegExp(r'[^0-9A-F]'), '');
  if (!s.contains(':') && plain.length == 12) {
    final parts = <String>[];
    for (var i = 0; i < 12; i += 2) {
      parts.add(plain.substring(i, i + 2));
    }
    s = parts.join(':');
  }
  return s;
}

/// `FF55AA0014` / `FF 55 AA` / `0xFF,0x55` → 字节。非法返回 null。
Uint8List? parseHex(String raw) {
  var s = raw.trim();
  if (s.isEmpty) return Uint8List(0);
  s = s.replaceAll(RegExp(r'0[xX]'), ' ');
  s = s.replaceAll(RegExp(r'[,;:\-_/]'), ' ');
  s = s.replaceAll(RegExp(r'\s+'), ' ').trim();
  if (s.isEmpty) return Uint8List(0);
  final out = <int>[];
  for (final token in s.split(' ')) {
    if (token.isEmpty) continue;
    if (token.length <= 2) {
      if (!RegExp(r'^[0-9a-fA-F]{1,2}$').hasMatch(token)) return null;
      out.add(int.parse(token, radix: 16) & 0xFF);
      continue;
    }
    if (token.length.isOdd) return null;
    for (var i = 0; i < token.length; i += 2) {
      final pair = token.substring(i, i + 2);
      if (!RegExp(r'^[0-9a-fA-F]{2}$').hasMatch(pair)) return null;
      out.add(int.parse(pair, radix: 16) & 0xFF);
    }
  }
  return Uint8List.fromList(out);
}

/// 字节 → `FF55AA0014`（连续，比对用）。
String compactHex(List<int> bytes) => bytes
    .map((b) => b.toRadixString(16).padLeft(2, '0').toUpperCase())
    .join();

/// 字节 → `FF 55 AA 00 14`（带空格，日志/记录用）。
String spacedHex(List<int> bytes) => bytes
    .map((b) => b.toRadixString(16).padLeft(2, '0').toUpperCase())
    .join(' ');
