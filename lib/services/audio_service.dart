import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

import '../core/logger.dart';

class AudioAnalysisResult {
  final double metric;
  final double peakFrequency;
  final double overallRms;
  final bool hasSignal;

  const AudioAnalysisResult({
    required this.metric,
    required this.peakFrequency,
    required this.overallRms,
    required this.hasSignal,
  });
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

      AppLogger.instance.info(
        '音频分析：1kHz指标=${metric.toStringAsFixed(4)}，'
        '峰值频率=${peakFrequency.toStringAsFixed(1)}Hz，'
        '整体RMS=${overallRms.toStringAsFixed(5)}',
      );
      return AudioAnalysisResult(
        metric: metric,
        peakFrequency: peakFrequency,
        overallRms: overallRms,
        hasSignal: true,
      );
    } finally {
      if (await pcmFile.exists()) await pcmFile.delete();
    }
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

  double _goertzelPower(Float32List data, int count, int sampleRate, int frequency) {
    final omega = 2 * math.pi * frequency / sampleRate;
    final coeff = 2 * math.cos(omega);
    var s0 = 0.0;
    var s1 = 0.0;
    var s2 = 0.0;
    for (var i = 0; i < count; i++) {
      s0 = data[i] + coeff * s1 - s2;
      s2 = s1;
      s1 = s0;
    }
    return s1 * s1 + s2 * s2 - coeff * s1 * s2;
  }
}
