import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

import '../core/config.dart';
import '../core/logger.dart';

class AudioAnalysisResult {
  final double metric;
  final double peakFrequency;
  final double overallRms;
  final bool hasSignal;

  /// 底噪检测结果（没开检测 / 测不到静音段时为 null）。
  final AudioNoiseResult? noise;

  const AudioAnalysisResult({
    required this.metric,
    required this.peakFrequency,
    required this.overallRms,
    required this.hasSignal,
    this.noise,
  });
}

/// 底噪检测结果。
class AudioNoiseResult {
  /// 是否真的测到了（有没有足够的静音段）。
  final bool measured;

  /// 底噪电平（dBFS）。
  final double floorDbfs;

  /// 底噪相对 1kHz 测试音的信噪比（dB）；没有测试音时为 −1。
  final double snrDb;

  /// 静音段里最强的窄带分量。
  final double peakHz;
  final double peakDbfs;

  /// 不通过的具体原因（空 = 通过）。
  final List<String> reasons;

  const AudioNoiseResult({
    required this.measured,
    required this.floorDbfs,
    this.snrDb = -1,
    this.peakHz = 0,
    this.peakDbfs = -120,
    this.reasons = const [],
  });

  bool get ok => reasons.isEmpty;

  bool get hasTone => snrDb >= 0;

  /// 一行数字摘要，写进步骤详情 / 日志。
  String get summary {
    if (!measured) return '底噪：未测到静音段';
    final b = StringBuffer('底噪 ${_db(floorDbfs)} dBFS');
    if (hasTone) b.write(' · 信噪比 ${snrDb.toStringAsFixed(1)} dB');
    if (peakHz > 0) {
      b.write(' · 最强单频 ${peakHz.toStringAsFixed(0)}Hz ${_db(peakDbfs)} dBFS');
    }
    return b.toString();
  }

  static String _db(double v) => v <= -100 ? '-∞' : v.toStringAsFixed(1);
}

class AudioService {
  AudioService._();

  static final AudioService instance = AudioService._();
  static const MethodChannel _channel = MethodChannel('c3_4g/native_audio');

  Future<void> playTone({
    int frequency = 1000,
    required int durationMs,
  }) async {
    try {
      await _channel.invokeMethod<bool>('playTone', {
        'frequency': frequency,
        'durationMs': durationMs,
      });
    } on PlatformException catch (e) {
      throw Exception('播放 1kHz 声音失败：${e.message}');
    }
  }

  /// 解码音频并算 1kHz 指标。
  ///
  /// [limitSeconds] > 0 时**只解码前面这么多秒**（原生侧解到就停，不落全量 PCM）。
  /// 老化验收的整段录音是 300 秒，全量解码要 28 MB PCM，纯属浪费；
  /// 裁 20 秒足够覆盖「2 秒静音 + 1 秒 1kHz」的 6 个完整周期。
  ///
  /// [analysisSeconds] 是参与 Goertzel 计算的秒数：
  ///  - PCB 测试沿用 3 秒（播放是 2 秒连续 1kHz，取开头即可）；
  ///  - 老化传 20，让整个裁剪段都参与，避免刚好切在静音段上。
  /// [writeClipPath] 非空时，把**解码出来的前段 PCM 落成 WAV** 写到这里。
  ///
  /// 现场试听只想要分析用的那 20 秒，而不是把 5 分钟整段放一遍；直接复用
  /// 这次解码结果写 WAV，避免为了试听再解一遍码、也避免整段外放听不出重点。
  Future<AudioAnalysisResult> analyzeFile(
    File file, {
    int limitSeconds = 0,
    int analysisSeconds = 3,
    String? writeClipPath,
    NoiseCheckConfig? noise,
  }) async {
    final temp = await getTemporaryDirectory();
    final pcmFile = File(
      '${temp.path}/c3_audio_${DateTime.now().millisecondsSinceEpoch}.pcm',
    );
    try {
      final info = await _channel.invokeMapMethod<String, dynamic>('decodeToPcm', {
        'inputPath': file.path,
        'outputPath': pcmFile.path,
        'limitMs': limitSeconds > 0 ? limitSeconds * 1000 : 0,
      });
      final sampleRate = (info?['sampleRate'] as num?)?.toInt() ?? 48000;
      final channels = (info?['channels'] as num?)?.toInt() ?? 1;
      final bytes = await pcmFile.readAsBytes();
      if (writeClipPath != null && writeClipPath.isNotEmpty && bytes.isNotEmpty) {
        final want = limitSeconds > 0
            ? sampleRate * channels * 2 * limitSeconds
            : bytes.length;
        final clipLen = math.min(bytes.length, want);
        await _writeWav(
          writeClipPath,
          Uint8List.sublistView(bytes, 0, clipLen),
          sampleRate,
          channels,
        );
      }
      final sampleCount = bytes.length ~/ 2;
      if (sampleCount < sampleRate) {
        return const AudioAnalysisResult(
          metric: 0,
          peakFrequency: 0,
          overallRms: 0,
          hasSignal: false,
        );
      }

      // 读入窗口：默认 10 秒（PCB 测试的老行为），裁剪模式下按裁剪长度读。
      final readSeconds = limitSeconds > 0 ? limitSeconds : 10;
      final maxSamples = math.min(sampleCount, sampleRate * readSeconds);
      final data = Float32List(maxSamples);
      final bd = ByteData.sublistView(bytes);
      var overallSum = 0.0;
      for (var i = 0; i < maxSamples; i++) {
        final value = bd.getInt16(i * 2, Endian.little) / 32768.0;
        data[i] = value;
        overallSum += value * value;
      }
      final overallRms = math.sqrt(overallSum / maxSamples);
      final hasSignal = overallRms > 0.00001;
      if (!hasSignal) {
        return AudioAnalysisResult(
          metric: 0,
          peakFrequency: 0,
          overallRms: overallRms,
          hasSignal: false,
        );
      }

      final winSec = analysisSeconds > 0 ? analysisSeconds : 3;
      final analysisSamples = math.min(maxSamples, sampleRate * winSec);
      final power1k = _goertzelPower(data, analysisSamples, sampleRate, 1000);
      final rms1k = math.sqrt(2 * power1k / analysisSamples);
      final metric = (rms1k / overallRms).clamp(0.0, 1.0).toDouble();

      var peakFrequency = 1000.0;
      var peakPower = power1k;
      for (var freq = 900; freq <= 1100; freq += 5) {
        final power = _goertzelPower(data, analysisSamples, sampleRate, freq);
        if (power > peakPower) {
          peakPower = power;
          peakFrequency = freq.toDouble();
        }
      }

      final noiseResult = (noise != null && noise.enabled)
          ? _checkNoise(data, sampleRate, channels, noise)
          : null;

      AppLogger.instance.info(
        '音频分析：1kHz指标=${metric.toStringAsFixed(4)}，'
        '峰值频率=${peakFrequency.toStringAsFixed(1)}Hz，'
        '整体RMS=${overallRms.toStringAsFixed(5)}'
        '${noiseResult == null ? '' : '，${noiseResult.summary}'}',
      );
      return AudioAnalysisResult(
        metric: metric,
        peakFrequency: peakFrequency,
        overallRms: overallRms,
        hasSignal: true,
        noise: noiseResult,
      );
    } finally {
      if (await pcmFile.exists()) await pcmFile.delete();
    }
  }

  /// 静音段底噪检测。
  ///
  /// 思路（对着现场那段「安静环境下的底噪」录音定的）：
  /// 1. 跳过开头 [NoiseCheckConfig.skipMs]，避免开录瞬间的碰触「咚」声；
  /// 2. 按 50 ms 切帧算 RMS，取 p20 当静音参考，≤1.5×p20 的帧算「静音帧」；
  ///    老化是 1 秒响 / 2 秒停，静音帧天然占多数；PCB 是响完后一直停，也能取到；
  ///    **先看 p90 是否 ≥ 2×p20**——没有「响/静」对比（整段一个电平）就不判，
  ///    否则「录音只抓到 2 秒测试音」会被误判成底噪大；
  /// 3. 静音帧的 RMS 就是**底噪电平**（dBFS）——这段样本实测 −35.6 dBFS；
  /// 4. 非静音帧里 1kHz 明显（≥3×底噪）的当**测试音帧**，两者 RMS 相除得**信噪比**；
  ///    这样判据不受麦克风增益影响（增益高了底噪和测试音一起高）；
  /// 5. 静音帧里再扫一遍 40~8000 Hz（跳过 900~1100 测试音），
  ///    最强窄带分量比底噪高 [NoiseCheckConfig.peakMarginDb] 就判「有频率点」，
  ///    用来兜啸叫 / 自激 / 工频这种单频问题；样本这段是宽带噪声，没有单频。
  AudioNoiseResult _checkNoise(
    Float32List data,
    int sampleRate,
    int channels,
    NoiseCheckConfig cfg,
  ) {
    final ch = channels <= 0 ? 1 : channels;
    final total = data.length ~/ ch;
    if (total < sampleRate ~/ 2) {
      return const AudioNoiseResult(measured: false, floorDbfs: -120);
    }
    final mono = ch == 1 ? data : Float32List(total);
    if (ch != 1) {
      for (var i = 0; i < total; i++) {
        mono[i] = data[i * ch];
      }
    }

    final totalMs = total * 1000 ~/ sampleRate;
    final skipMs = cfg.skipMs <= 0 ? 0 : math.min(cfg.skipMs, totalMs ~/ 4);
    final start = skipMs * sampleRate ~/ 1000;
    final frameLen = math.max(64, (0.05 * sampleRate).round());
    final frameCount = (total - start) ~/ frameLen;
    if (frameCount < 4) {
      return const AudioNoiseResult(measured: false, floorDbfs: -120);
    }

    final sums = List<double>.filled(frameCount, 0);
    final rms = List<double>.filled(frameCount, 0);
    for (var f = 0; f < frameCount; f++) {
      final base = start + f * frameLen;
      var s = 0.0;
      for (var i = 0; i < frameLen; i++) {
        final v = mono[base + i];
        s += v * v;
      }
      sums[f] = s;
      rms[f] = math.sqrt(s / frameLen);
    }

    final sorted = List<double>.from(rms)..sort();
    final p20 = _percentile(sorted, 0.20);
    final p90 = _percentile(sorted, 0.90);
    // 必须存在「响 / 静」对比，否则量不到真正的底噪：
    // 例如录音里只抓到 2 秒测试音、全程一个电平，按最低电平当"底噪"会把
    // 好机判成底噪大。这种情况直接不判（交给 1kHz 指标那一层），绝不误杀。
    if (p90 < 2 * math.max(p20, 1e-9)) {
      return const AudioNoiseResult(measured: false, floorDbfs: -120);
    }
    final quietLimit = math.max(1.5 * p20, 1e-6);
    final quiet = List<bool>.filled(frameCount, false);
    var quietSq = 0.0;
    var quietFrames = 0;
    for (var f = 0; f < frameCount; f++) {
      if (rms[f] <= quietLimit) {
        quiet[f] = true;
        quietSq += sums[f];
        quietFrames++;
      }
    }
    // 静音段太短（< 0.4 秒）时统计不可信，同样不判。
    if (quietFrames < 8) {
      return const AudioNoiseResult(measured: false, floorDbfs: -120);
    }
    final noiseRms = math.sqrt(quietSq / (quietFrames * frameLen));
    final floorDb = 20 * math.log(math.max(noiseRms, 1e-9)) / math.ln10;

    // 测试音帧：1kHz 分量显著高于底噪的帧（区分「有声」和「只有底噪」）。
    final toneThr = math.max(3 * noiseRms, 0.01);
    var toneSq = 0.0;
    var toneFrames = 0;
    for (var f = 0; f < frameCount; f++) {
      if (quiet[f]) continue;
      final base = start + f * frameLen;
      final p = _goertzelPower(mono, frameLen, sampleRate, 1000, offset: base);
      final amp = math.sqrt(2 * p / frameLen);
      if (amp >= toneThr) {
        toneSq += sums[f];
        toneFrames++;
      }
    }
    final hasTone = toneFrames >= 2;
    final toneRms =
        hasTone ? math.sqrt(toneSq / (toneFrames * frameLen)) : 0.0;
    final snrDb = hasTone && noiseRms > 1e-9
        ? 20 * math.log(toneRms / noiseRms) / math.ln10
        : -1.0;

    // 静音段里找最强的窄带分量（最多拼 0.5 秒，省算力）。
    final limit = math.min(sampleRate ~/ 2, quietFrames * frameLen);
    final buf = Float32List(limit);
    var pos = 0;
    for (var f = 0; f < frameCount && pos < limit; f++) {
      if (!quiet[f]) continue;
      final base = start + f * frameLen;
      final n = math.min(frameLen, limit - pos);
      for (var i = 0; i < n; i++) {
        buf[pos + i] = mono[base + i];
      }
      pos += n;
    }
    var peakHz = 0.0;
    var peakPower = 0.0;
    for (var hz = 40; hz <= 8000; hz += 25) {
      if (hz >= 900 && hz <= 1100) continue; // 跳过 1kHz 测试音本身
      final p = _goertzelPower(buf, pos, sampleRate, hz);
      if (p > peakPower) {
        peakPower = p;
        peakHz = hz.toDouble();
      }
    }
    final peakDb = pos == 0
        ? -120.0
        : 20 * math.log(math.max(math.sqrt(2 * peakPower / pos), 1e-9)) /
            math.ln10;

    final reasons = <String>[];
    if (cfg.floorDbfs != 0 && floorDb >= cfg.floorDbfs) {
      reasons.add('底噪 ${_fmtDb(floorDb)} dBFS ≥ 门限 '
          '${_fmtDb(cfg.floorDbfs)} dBFS');
    }
    if (cfg.minSnrDb > 0 && hasTone && snrDb < cfg.minSnrDb) {
      reasons.add('底噪信噪比 ${snrDb.toStringAsFixed(1)} dB < '
          '${cfg.minSnrDb.toStringAsFixed(1)} dB');
    }
    if (cfg.peakMarginDb > 0 && peakDb >= floorDb + cfg.peakMarginDb) {
      reasons.add('静音段有 ${peakHz.toStringAsFixed(0)}Hz 窄带干扰（'
          '${_fmtDb(peakDb)} dBFS，比底噪高 '
          '${(peakDb - floorDb).toStringAsFixed(1)} dB）');
    }
    return AudioNoiseResult(
      measured: true,
      floorDbfs: floorDb,
      snrDb: snrDb,
      peakHz: peakHz,
      peakDbfs: peakDb,
      reasons: reasons,
    );
  }

  static String _fmtDb(double v) => v <= -100 ? '-∞' : v.toStringAsFixed(1);

  /// 已排序列表的分位数（0~1）。
  static double _percentile(List<double> sorted, double q) {
    if (sorted.isEmpty) return 0;
    final pos = (sorted.length - 1) * q;
    final lo = pos.floor();
    final hi = pos.ceil();
    if (lo == hi) return sorted[lo];
    return sorted[lo] + (sorted[hi] - sorted[lo]) * (pos - lo);
  }

  /// 把 16bit 小端裸 PCM 包成标准 WAV，播放器/系统都能直接放。
  Future<void> _writeWav(
    String path,
    Uint8List pcm,
    int sampleRate,
    int channels,
  ) async {
    final ch = channels <= 0 ? 1 : channels;
    final dataLen = pcm.length;
    final byteRate = sampleRate * ch * 2;
    final header = ByteData(44);
    void tag(int offset, String s) {
      for (var i = 0; i < s.length; i++) {
        header.setUint8(offset + i, s.codeUnitAt(i));
      }
    }

    tag(0, 'RIFF');
    header.setUint32(4, 36 + dataLen, Endian.little);
    tag(8, 'WAVE');
    tag(12, 'fmt ');
    header.setUint32(16, 16, Endian.little); // PCM 头长度
    header.setUint16(20, 1, Endian.little); // PCM
    header.setUint16(22, ch, Endian.little);
    header.setUint32(24, sampleRate, Endian.little);
    header.setUint32(28, byteRate, Endian.little);
    header.setUint16(32, ch * 2, Endian.little); // block align
    header.setUint16(34, 16, Endian.little); // 16bit
    tag(36, 'data');
    header.setUint32(40, dataLen, Endian.little);

    final sink = File(path).openWrite();
    sink.add(header.buffer.asUint8List());
    sink.add(pcm);
    await sink.close();
  }

  /// Goertzel 单频能量。
  ///
  /// [offset] 指定从哪一帧开始算：底噪检测要按 50 ms 帧逐帧看 1kHz，
  /// 不可能每帧都复制一份数据出来（20 秒 × 1000 帧太浪费）。
  double _goertzelPower(
    Float32List data,
    int count,
    int sampleRate,
    int frequency, {
    int offset = 0,
  }) {
    final omega = 2 * math.pi * frequency / sampleRate;
    final coeff = 2 * math.cos(omega);
    var s0 = 0.0;
    var s1 = 0.0;
    var s2 = 0.0;
    final end = math.min(data.length, offset + count);
    for (var i = offset; i < end; i++) {
      s0 = data[i] + coeff * s1 - s2;
      s2 = s1;
      s1 = s0;
    }
    return s1 * s1 + s2 * s2 - coeff * s1 * s2;
  }
}
