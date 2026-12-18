import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/config.dart';
import '../core/debug_gesture.dart';
import '../core/logger.dart';
import '../data/api_client.dart';
import '../scan_input/scan_input.dart';
import '../services/batch_queue.dart';
import '../services/csv_auto_export.dart';
import '../services/csv_export.dart';
import '../services/ship_runner.dart';
import '../widgets/queue_result_table.dart';
import '../widgets/section_card.dart';
import '../widgets/step_table.dart';

/// 发货整备页：多设备串行，一台跑完自动跑下一台。
class ShipPage extends StatefulWidget {
  const ShipPage({super.key, required this.api});

  final ApiClient api;

  @override
  State<ShipPage> createState() => _ShipPageState();
}

class _ShipPageState extends State<ShipPage> {
  final TextEditingController _sns = TextEditingController();
  final TextEditingController _rssi = TextEditingController(text: '23');
  final TextEditingController _rssiDay = TextEditingController(text: '29');
  final TextEditingController _rebootWait = TextEditingController(text: '10');
  final TextEditingController _recordTimeout = TextEditingController(text: '90');
  final TextEditingController _bleTimeout = TextEditingController(text: '65');
  final TextEditingController _bleScan = TextEditingController(text: '20');

  /// 是否等「格式化完成」回包。不勾 = 发完指令直接下一台（省 60s+/台）。
  bool _bleWaitReply = true;
  bool _exporting = false;

  late final BatchQueueController _queue;

  @override
  void initState() {
    super.initState();
    _queue = BatchQueueController(
      stepNames: ShipRunner.stepNames,
      csvBusinessName: CsvExport.businessShip,
      runOne: (sn, enabled, onStep) {
        final runner = ShipRunner(
          api: widget.api,
          config: _config(),
          onStep: onStep,
          onLog: AppLogger.instance.info,
        );
        return runner.run(sn: sn, enabled: enabled);
      },
    )..addListener(_onQueue);
    _loadConfig();
  }

  void _onQueue() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _queue.removeListener(_onQueue);
    _queue.dispose();
    for (final c in [
      _sns,
      _rssi,
      _rebootWait,
      _recordTimeout,
      _bleTimeout,
      _bleScan,
    ]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _loadConfig() async {
    final p = await SharedPreferences.getInstance();
    if (!mounted) return;
    final rssi = int.tryParse(p.getString('ship_rssi') ?? '');
    final rssiDay = int.tryParse(p.getString('ship_rssi_day') ?? '');
    setState(() {
      _rssi.text = (rssi == null || rssi <= 0 || rssi > 31) ? '23' : '$rssi';
      _rssiDay.text =
          (rssiDay == null || rssiDay < 0 || rssiDay > 31) ? '29' : '$rssiDay';
      _rebootWait.text = p.getString('ship_reboot_wait') ?? '10';
      _recordTimeout.text = p.getString('ship_record_timeout') ?? '90';
      _bleTimeout.text = p.getString('ship_ble_timeout') ?? '65';
      _bleScan.text = p.getString('ship_ble_scan') ?? '20';
      _bleWaitReply = p.getBool('ship_ble_wait_reply') ?? true;
    });
  }

  Future<void> _saveConfig() async {
    final p = await SharedPreferences.getInstance();
    await p.setString('ship_rssi', _rssi.text);
    await p.setString('ship_rssi_day', _rssiDay.text);
    await p.setString('ship_reboot_wait', _rebootWait.text);
    await p.setString('ship_record_timeout', _recordTimeout.text);
    await p.setString('ship_ble_timeout', _bleTimeout.text);
    await p.setString('ship_ble_scan', _bleScan.text);
    await p.setBool('ship_ble_wait_reply', _bleWaitReply);
  }

  ShipConfig _config() => ShipConfig(
        rssiThreshold: (int.tryParse(_rssi.text.trim()) ?? 23).clamp(0, 31),
        rssiDayThreshold:
            (int.tryParse(_rssiDay.text.trim()) ?? 29).clamp(0, 31),
        rebootWaitSeconds:
            (int.tryParse(_rebootWait.text.trim()) ?? 10).clamp(0, 300),
        recordCheckTimeoutSeconds:
            (int.tryParse(_recordTimeout.text.trim()) ?? 90).clamp(10, 600),
        bleTimeoutSeconds:
            (int.tryParse(_bleTimeout.text.trim()) ?? 65).clamp(10, 300),
        bleScanTimeoutSeconds:
            (int.tryParse(_bleScan.text.trim()) ?? 20).clamp(5, 120),
        bleWaitReply: _bleWaitReply,
      );

  Future<void> _scan() async {
    final codes = await ScanInput.open(context);
    if (codes == null || codes.isEmpty || !mounted) return;
    final merged = {...parseSnList(_sns.text), ...codes}.toList();
    setState(() => _sns.text = merged.join('\n'));
  }

  Future<void> _start() async {
    final list = parseSnList(_sns.text);
    if (list.isEmpty) {
      AppLogger.instance.error('请先输入或扫描至少一个 SM 码');
      return;
    }
    await _saveConfig();
    if (!mounted) return;
    FocusScope.of(context).unfocus();
    await _queue.start(list);
  }

  /// 手动导出「全部记录」（含之前已自动导出过的；只要没删除就全部导出）。
  Future<void> _exportCsv() async {
    if (_exporting) return;
    setState(() => _exporting = true);
    try {
      final files = await _queue.exportCsv(CsvExport.businessShip);
      if (!mounted) return;
      if (files.isEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('没有可导出的记录')),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('导出失败：$e')),
        );
      }
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final running = _queue.running;
    return ListView(
      padding: const EdgeInsets.all(12),
      children: [
        SectionCard(
          title: 'SM码队列（多设备串行）',
          child: Column(
            children: [
              DebugZone(
                name: '发货SM码批量输入',
                parent: '发货页',
                child: TextField(
                  controller: _sns,
                  enabled: !running,
                  minLines: 3,
                  maxLines: 6,
                  decoration: const InputDecoration(
                    labelText: 'SM码（一行一个，可整列粘贴）',
                    hintText: 'ZEEKR20260101800895\nZEEKR20260101800896\n…最多一次 20+ 台',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                ),
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      icon: const Icon(Icons.clear),
                      label: const Text('清空'),
                      onPressed: running ? null : () => _sns.clear(),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: OutlinedButton.icon(
                      icon: const Icon(Icons.qr_code_scanner),
                      label: const Text('扫码追加'),
                      onPressed: running ? null : _scan,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              if (!running)
                FilledButton.icon(
                  icon: const Icon(Icons.play_arrow),
                  label: Text('开始队列（${parseSnList(_sns.text).length} 台）'),
                  style: FilledButton.styleFrom(
                      minimumSize: const Size(double.infinity, 44)),
                  onPressed: _start,
                )
              else
                FilledButton.icon(
                  icon: const Icon(Icons.stop),
                  label: Text(
                      '停止（当前第 ${_queue.current + 1}/${_queue.items.length} 台，跑完这台停）'),
                  style: FilledButton.styleFrom(
                    minimumSize: const Size(double.infinity, 44),
                    backgroundColor: Colors.red.shade600,
                  ),
                  onPressed: _queue.stop,
                ),
            ],
          ),
        ),
        SectionCard(
          title: '过程容器'
              '${_queue.current >= 0 && _queue.current < _queue.items.length ? ' · ${_queue.items[_queue.current].sn}' : ''}',
          child: Column(
            children: [
              StepTable(
                steps: _queue.steps,
                running: running,
                onToggle: _queue.toggle,
              ),
              const SizedBox(height: 10),
              if (_queue.items.isNotEmpty)
                QueueProgressBar(
                  total: _queue.items.length,
                  done: _queue.passCount + _queue.failCount,
                  pass: _queue.passCount,
                  fail: _queue.failCount,
                ),
            ],
          ),
        ),
        SectionCard(
          title: '配置容器',
          child: Column(
            children: [
              _numField(_rssi, '4G信号强度阈值（0~31，默认23，≥阈值算合格）'),
              const SizedBox(height: 8),
              _numField(_rssiDay, '最近一天4G最高阈值（0~31，默认29，历史出现过 > 阈值算合格）'),
              const SizedBox(height: 8),
              _numField(_rebootWait, '重启后等待秒数（默认10）'),
              const SizedBox(height: 8),
              _numField(_recordTimeout, '检查录音状态最多等多少秒（默认90）'),
              const SizedBox(height: 12),
              const Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  '蓝牙：按 SM 码找设备（每台的蓝牙名就是自己的 SM 码），不用配名字',
                  style: TextStyle(fontSize: 12, height: 1.5),
                ),
              ),
              const SizedBox(height: 8),
              SwitchListTile(
                value: _bleWaitReply,
                onChanged: _queue.running
                    ? null
                    : (v) => setState(() => _bleWaitReply = v),
                dense: true,
                contentPadding: EdgeInsets.zero,
                title: const Text('等待格式化回包（FF55AA001401）'),
                subtitle: Text(
                  _bleWaitReply
                      ? '勾上：一直等到回包或超时（最多 ${_bleTimeout.text.trim().isEmpty ? '65' : _bleTimeout.text.trim()} 秒），'
                          '拿到回包才算这台过。设备约 60s 才格式化完，20 台会很慢。'
                      : '不勾：发出 FF55AA0014 就断开、直接跑下一台，'
                          '每台省 60s+，但这一步只证明「指令已发出」。',
                  style: const TextStyle(fontSize: 12, height: 1.5),
                ),
              ),
              const SizedBox(height: 8),
              _numField(_bleTimeout, '等格式化完成回包秒数（默认65，设备约60s完成重启）'),
              const SizedBox(height: 8),
              _numField(_bleScan, '扫蓝牙设备超时秒数（默认20）'),
            ],
          ),
        ),
        SectionCard(
          title: '队列结果',
          child: Column(
            children: [
              QueueResultTable(items: _queue.items, showAudio: false),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  OutlinedButton(
                    onPressed: _queue.items.isEmpty || running
                        ? null
                        : () {
                            final table = _queue.tableRows();
                            setState(_queue.items.clear);
                            CsvAutoExport.instance.removeRows(
                              CsvExport.businessShip,
                              table,
                            );
                          },
                    child: const Text('清空结果'),
                  ),
                  FilledButton.icon(
                    icon: const Icon(Icons.file_download),
                    label: Text(_exporting ? '导出中…' : '导出CSV'),
                    onPressed: _exporting ? null : _exportCsv,
                  ),
                ],
              ),
            ],
          ),
        ),
        const SectionCard(
          title: '注意事项',
          child: Text(
            '1. 流程：开启开机录音 → 重启 → 等 10 秒 → 确认在录音 → 4G 信号 → 蓝牙格式化。\n'
            '2. 「重启」不等待回执（设备收到就当场重启，ACK 来不及回），只认平台是否收下指令。\n'
            '3. 重启后设备要先联网再上报 002 心跳，10 秒往往不够，\n'
            '   「检查是否在录音」会自动边等边查，最多等 90 秒。\n'
            '4. 蓝牙格式化走 BLE 直连（平台指令白名单里没有这条）：\n'
            '   按 SM 码扫蓝牙 → 连上 → 订阅 6e400003 → 发 FF55AA0014。\n'
            '5. 「等待格式化回包」勾上：等 FF55AA001401（最多 65 秒，设备约 60 秒'
            '格式化完并重启），拿到才算这台过，20 台会很慢。\n'
            '   不勾：发完指令就断开、直接下一台，每台省 60 秒以上，'
            '但这一步只证明指令发出去了。\n'
            '6. 蓝牙名就是 SM 码，所以 20 台一起通电也不会连错；\n'
            '   扫不到多半是设备没上电 / 离太远 / 手机蓝牙没开。\n'
            '7. 第一次用会弹蓝牙权限，选「允许」；拒绝过要到系统设置里手动打开。',
            style: TextStyle(fontSize: 13, height: 1.6),
          ),
        ),
      ],
    );
  }

  Widget _numField(TextEditingController controller, String label) {
    return TextField(
      controller: controller,
      enabled: !_queue.running,
      keyboardType: const TextInputType.numberWithOptions(decimal: true),
      decoration: InputDecoration(
        labelText: label,
        border: const OutlineInputBorder(),
        isDense: true,
      ),
    );
  }
}
