import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/config.dart';
import '../core/debug_gesture.dart';
import '../core/logger.dart';
import '../data/api_client.dart';
import '../scan_input/scan_input.dart';
import '../services/aging_runner.dart';
import '../services/batch_queue.dart';
import '../services/csv_auto_export.dart';
import '../services/csv_export.dart';
import '../services/test_runner.dart' show StepStatus;
import '../widgets/queue_result_table.dart';
import '../widgets/section_card.dart';
import '../widgets/step_table.dart';

/// 老化验收页：多设备串行，一台跑完自动跑下一台。
class AgingPage extends StatefulWidget {
  const AgingPage({super.key, required this.api});

  final ApiClient api;

  @override
  State<AgingPage> createState() => _AgingPageState();
}

class _AgingPageState extends State<AgingPage> {
  final TextEditingController _sns = TextEditingController();
  final TextEditingController _rssi = TextEditingController(text: '23');
  final TextEditingController _rssiDay = TextEditingController(text: '29');
  final TextEditingController _clip = TextEditingController(text: '20');
  final TextEditingController _minSec = TextEditingController(text: '285');
  final TextEditingController _maxSec = TextEditingController(text: '315');
  final TextEditingController _recentHours = TextEditingController(text: '48');
  final TextEditingController _attempts = TextEditingController(text: '3');
  final TextEditingController _threshold = TextEditingController(text: '0.6');

  /// 底噪检测：默认开（老化循环里的静音段正好用来量底噪）。
  bool _noiseCheck = true;
  final TextEditingController _noiseFloor = TextEditingController(text: '-48');
  final TextEditingController _noiseSnr = TextEditingController(text: '20');

  late final BatchQueueController _queue;

  /// 当前这台设备的「判定音频」：只留分析用的那 20 秒 WAV。
  /// 通过 = 合格那条；失败 = 最后试的那条。步骤表点状态就能放。
  String? _audioPath;
  String _audioCaption = '';
  bool _exporting = false;

  @override
  void initState() {
    super.initState();
    _queue = BatchQueueController(
      stepNames: AgingRunner.stepNames,
      csvBusinessName: CsvExport.businessAging,
      runOne: (sn, enabled, onStep) {
        // 换设备了，上一台的音频不再对应这张步骤表。
        _audioPath = null;
        _audioCaption = '';
        final runner = AgingRunner(
          api: widget.api,
          config: _config(),
          onStep: onStep,
          onLog: AppLogger.instance.info,
          onAudioReady: (path, caption) {
            _audioPath = path;
            _audioCaption = caption;
            if (mounted) setState(() {});
          },
        );
        return runner.run(sn: sn, enabled: enabled);
      },
    )..addListener(_onQueue);
    _loadConfig();
  }

  void _onQueue() {
    if (mounted) setState(() {});
  }

  /// 只有「找录音并分析」这一步、且已经有判定音频时，才允许点状态试听。
  bool _canPlayAudio(int index) {
    if (index != AgingRunner.audioStepIndex) return false;
    if (index >= _queue.steps.length) return false;
    final st = _queue.steps[index].status;
    if (st != StepStatus.pass && st != StepStatus.fail) return false;
    return (_audioPath ?? '').isNotEmpty;
  }

  Future<void> _playAudio() async {
    final path = _audioPath;
    if (path == null || path.isEmpty) return;
    await playAudioPath(context, path, _audioCaption);
  }

  @override
  void dispose() {
    _queue.removeListener(_onQueue);
    _queue.dispose();
    for (final c in [
      _sns,
      _rssi,
      _rssiDay,
      _clip,
      _minSec,
      _maxSec,
      _recentHours,
      _attempts,
      _threshold,
      _noiseFloor,
      _noiseSnr,
    ]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _loadConfig() async {
    final p = await SharedPreferences.getInstance();
    if (!mounted) return;
    setState(() {
      _rssi.text = _normRssi(p.getString('aging_rssi'));
      _rssiDay.text = _normRssiDay(p.getString('aging_rssi_day'));
      _clip.text = p.getString('aging_clip') ?? '20';
      _minSec.text = p.getString('aging_min_sec') ?? '285';
      _maxSec.text = p.getString('aging_max_sec') ?? '315';
      _recentHours.text = p.getString('aging_recent_h') ?? '48';
      _attempts.text = p.getString('aging_attempts') ?? '3';
      _threshold.text = p.getString('aging_threshold') ?? '0.6';
      _noiseCheck = p.getBool('aging_noise_check') ?? true;
      _noiseFloor.text = p.getString('aging_noise_floor') ?? '-48';
      _noiseSnr.text = p.getString('aging_noise_snr') ?? '20';
    });
  }

  String _normRssi(String? raw) {
    final v = int.tryParse(raw?.trim() ?? '');
    if (v == null || v <= 0 || v > 31) return '23';
    return '$v';
  }

  String _normRssiDay(String? raw) {
    final v = int.tryParse(raw?.trim() ?? '');
    if (v == null || v < 0 || v > 31) return '29';
    return '$v';
  }

  Future<void> _saveConfig() async {
    final p = await SharedPreferences.getInstance();
    await p.setString('aging_rssi', _rssi.text);
    await p.setString('aging_rssi_day', _rssiDay.text);
    await p.setString('aging_clip', _clip.text);
    await p.setString('aging_min_sec', _minSec.text);
    await p.setString('aging_max_sec', _maxSec.text);
    await p.setString('aging_recent_h', _recentHours.text);
    await p.setString('aging_attempts', _attempts.text);
    await p.setString('aging_threshold', _threshold.text);
    await p.setBool('aging_noise_check', _noiseCheck);
    await p.setString('aging_noise_floor', _noiseFloor.text);
    await p.setString('aging_noise_snr', _noiseSnr.text);
  }

  AgingConfig _config() {
    final minSec = (int.tryParse(_minSec.text.trim()) ?? 285).clamp(10, 3600);
    final maxSec = (int.tryParse(_maxSec.text.trim()) ?? 315).clamp(10, 3600);
    return AgingConfig(
      rssiThreshold: (int.tryParse(_rssi.text.trim()) ?? 23).clamp(0, 31),
      rssiDayThreshold:
          (int.tryParse(_rssiDay.text.trim()) ?? 29).clamp(0, 31),
      clipSeconds: (int.tryParse(_clip.text.trim()) ?? 20).clamp(3, 120),
      recordMinSec: minSec <= maxSec ? minSec : maxSec,
      recordMaxSec: minSec <= maxSec ? maxSec : minSec,
      recentHours: (int.tryParse(_recentHours.text.trim()) ?? 48).clamp(1, 720),
      maxAttempts: (int.tryParse(_attempts.text.trim()) ?? 3).clamp(1, 5),
      audioThreshold:
          (double.tryParse(_threshold.text.trim()) ?? 0.6).clamp(0.0, 1.0),
      noiseCheck: _noiseCheck,
      noiseFloorDbfs:
          (double.tryParse(_noiseFloor.text.trim()) ?? -48).clamp(-120.0, 0.0),
      noiseMinSnrDb:
          (double.tryParse(_noiseSnr.text.trim()) ?? 20).clamp(0.0, 120.0),
    );
  }

  Future<void> _scan() async {
    final codes = await ScanInput.open(context);
    if (codes == null || codes.isEmpty || !mounted) return;
    final exist = parseSnList(_sns.text);
    final merged = {...exist, ...codes}.toList();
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
      final files = await _queue.exportCsv(CsvExport.businessAging);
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
                name: '老化SM码批量输入',
                parent: '老化验收页',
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
                canPlay: _canPlayAudio,
                onPlay: (_) => _playAudio(),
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
              _numField(_clip, '裁剪分析长度（秒，默认20，只解这么多省算力）'),
              const SizedBox(height: 8),
              _numField(_minSec, '合格录音时长下限（秒，默认285）'),
              const SizedBox(height: 8),
              _numField(_maxSec, '合格录音时长上限（秒，默认315）'),
              const SizedBox(height: 8),
              _numField(_recentHours, '只看最近多少小时内开始的录音（默认48）'),
              const SizedBox(height: 8),
              _numField(_attempts, '不合格时最多换几条录音重试（默认3）'),
              const SizedBox(height: 8),
              _numField(_threshold, '自动音频分析阈值（0~1，默认0.6）'),
              const SizedBox(height: 8),
              _noiseSwitch(),
              if (_noiseCheck) ...[
                const SizedBox(height: 8),
                _numField(_noiseFloor, '底噪门限（dBFS，默认-48，静音段≥此值判底噪大）',
                    signed: true),
                const SizedBox(height: 8),
                _numField(_noiseSnr, '底噪信噪比门限（dB，默认20，0=不判）',
                    signed: true),
              ],
            ],
          ),
        ),
        SectionCard(
          title: '队列结果',
          child: Column(
            children: [
              QueueResultTable(items: _queue.items),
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
                              CsvExport.businessAging,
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
            '1. 老化时设备自己在循环放「2 秒静音 + 1 秒 1kHz」，手机不需要放音。\n'
            '2. 只分析「最近 48 小时内开始录制 + 时长 285~315 秒」的整段录音；\n'
            '   按录制时间筛，不按上传时间（有 4 月录制 12 月补传的旧音频）。\n'
            '3. 一条不合格会自动换下一条，最多试 3 条，全不合格才判 FAIL；\n'
            '   判定线是「1kHz 能量占比 ≥ 0.6」，正常老化音频远高于它。\n'
            '4. 「找录音并分析」这一步点「通过」或「失败」都能试听判定音频，\n'
            '   放的就是分析用的那 20 秒（不是整段 5 分钟）：通过听合格那条，\n'
            '   失败听最后一条，直接判断是麦克风没声还是音源没放/没对准。\n'
            '5. 结果表也有「试听」列（同一条 20 秒录音）；导出的 CSV 只记数据\n'
            '   （指标 / 峰值 / 判定录音编号 / 步骤明细），不带音频文件。\n'
            '6. 队列里某台失败不影响后续设备，接着自动跑下一台。\n'
            '7. 最后一步「下发结束录音」即使前面失败也会执行，避免影响下一台。',
            style: TextStyle(fontSize: 13, height: 1.6),
          ),
        ),
      ],
    );
  }

  Widget _numField(TextEditingController controller, String label,
      {bool signed = false}) {
    return TextField(
      controller: controller,
      enabled: !_queue.running,
      keyboardType: TextInputType.numberWithOptions(signed: signed, decimal: true),
      decoration: InputDecoration(
        labelText: label,
        border: const OutlineInputBorder(),
        isDense: true,
      ),
    );
  }

  /// 底噪检测总开关。默认开；关掉只看 1kHz 能量占比。
  Widget _noiseSwitch() {
    return Row(
      children: [
        const Expanded(
          child: Text('底噪检测（默认开）', style: TextStyle(fontSize: 13.5)),
        ),
        Switch(
          value: _noiseCheck,
          onChanged: _queue.running ? null : (v) => setState(() => _noiseCheck = v),
        ),
      ],
    );
  }
}