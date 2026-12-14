/// 【接口层 · 第 4 层】平台返回数据的解释器。
///
/// 平台把同一件事放在哪个字段、嵌套几层、用字符串还是数字，
/// 全部在这一个文件里翻译成干净的结构。平台改报文结构时**只改这里**。
///
/// 本文件**不 import 领域模型**（避免 api ↔ data 循环依赖），
/// 只做 Map/List 层的整理；组装成 `DeviceInfo` 等对象由 `gateway.dart` 负责。
///
/// 目录约定见 `lib/api/README.md`。
library;

import 'dart:convert';

import 'fields.dart';

/// 一次心跳查询的整理结果。
class HeartbeatSnapshot {
  const HeartbeatSnapshot({
    required this.latest,
    required this.raw,
    required this.fullAtMs,
  });

  /// 最新一条心跳行（可能不是完整报文）。
  final Map<String, dynamic> latest;

  /// 用于取业务字段的那份报文：优先最近的完整报文（dataType=002），
  /// 没有完整报文时退回最新一条。
  final Map<String, dynamic> raw;

  /// 完整报文的服务端时间（毫秒）；0 表示这批心跳里没有 002。
  final int fullAtMs;

  bool get isEmpty => latest.isEmpty;
  bool get hasFull => fullAtMs > 0;
}

/// `rawPayload` 有时是对象、有时是被序列化过的字符串，统一成 Map。
Map<String, dynamic> parseRawPayload(Object? raw) {
  if (raw is Map) return Map<String, dynamic>.from(raw);
  if (raw is String && raw.isNotEmpty) {
    try {
      final value = jsonDecode(raw);
      if (value is Map) return Map<String, dynamic>.from(value);
    } catch (_) {}
  }
  return const {};
}

/// 从心跳分页结果里挑出「最新一条」和「最近一条完整报文」。
///
/// 列表按时间倒序，第一条 `dataType=002` 就是最近一条完整报文。
/// 设备两种心跳轮流上报：001 只有 7 个字段，002 才是全量。
HeartbeatSnapshot pickHeartbeat(List<Map<String, dynamic>> rows) {
  if (rows.isEmpty) {
    return const HeartbeatSnapshot(
      latest: <String, dynamic>{},
      raw: <String, dynamic>{},
      fullAtMs: 0,
    );
  }
  final latest = rows.first;
  Map<String, dynamic>? full;
  var fullAtMs = 0;
  for (final row in rows) {
    final payload = parseRawPayload(row[PlatformField.rawPayload]);
    if (payload[PlatformField.dataType]?.toString() == HeartbeatType.full) {
      full = payload;
      fullAtMs = PlatformReader.asIntOr(row[PlatformField.createTime], 0);
      break;
    }
  }
  return HeartbeatSnapshot(
    latest: latest,
    raw: full ?? parseRawPayload(latest[PlatformField.rawPayload]),
    fullAtMs: fullAtMs,
  );
}

/// 录音文件一定以 OggS / RIFF / fLaC / ID3 / mp3 帧头开头，且远大于 1KB。
/// 服务端出错时返回的是 HTTP 200 + 一小段 JSON，靠这个判定挡掉。
bool looksLikeAudio(List<int> bytes) {
  if (bytes.length < 512) return false;
  bool at(int offset, List<int> sig) {
    if (bytes.length < offset + sig.length) return false;
    for (var i = 0; i < sig.length; i++) {
      if (bytes[offset + i] != sig[i]) return false;
    }
    return true;
  }

  if (at(0, [0x4F, 0x67, 0x67, 0x53])) return true; // OggS
  if (at(0, [0x52, 0x49, 0x46, 0x46])) return true; // RIFF
  if (at(0, [0x66, 0x4C, 0x61, 0x43])) return true; // fLaC
  if (at(0, [0x49, 0x44, 0x33])) return true; // ID3
  if (bytes[0] == 0xFF && (bytes[1] & 0xE0) == 0xE0) return true; // mp3 帧
  return false;
}

/// 下载回来的不是音频时，尽量把服务端原文原因挖出来。
String badAudioMessage(List<int> bytes, String contentType) {
  try {
    final json = jsonDecode(utf8.decode(bytes, allowMalformed: true));
    if (json is Map) {
      final msg = json[PlatformField.msg]?.toString() ?? '';
      final code = json[PlatformField.code]?.toString() ?? '';
      return '音频下载被服务器拒绝（code=$code）：$msg';
    }
  } catch (_) {}
  return '音频下载内容异常：${bytes.length} 字节，'
      '类型=${contentType.isEmpty ? '未知' : contentType}';
}
