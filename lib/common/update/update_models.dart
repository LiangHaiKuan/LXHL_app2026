/// 语义化版本（主.次.修），数值比较：1.10.0 > 1.9.0。
class SemanticVersion implements Comparable<SemanticVersion> {
  const SemanticVersion(this.major, this.minor, this.patch);

  final int major;
  final int minor;
  final int patch;

  static final RegExp _pattern = RegExp(r'^v?(\d+)\.(\d+)\.(\d+)');

  /// 解析 `1.2.3` / `v1.2.3` / `1.2.3+4` 等；解析不到返回 null。
  static SemanticVersion? tryParse(String raw) {
    final match = _pattern.firstMatch(raw.trim());
    if (match == null) return null;
    return SemanticVersion(
      int.parse(match.group(1)!),
      int.parse(match.group(2)!),
      int.parse(match.group(3)!),
    );
  }

  @override
  int compareTo(SemanticVersion other) {
    if (major != other.major) return major.compareTo(other.major);
    if (minor != other.minor) return minor.compareTo(other.minor);
    return patch.compareTo(other.patch);
  }

  bool operator >(SemanticVersion other) => compareTo(other) > 0;

  @override
  String toString() => '$major.$minor.$patch';
}

/// 云端一个可下载的升级包。
class AppRelease {
  const AppRelease({
    required this.appCode,
    required this.version,
    required this.fileName,
    required this.path,
    this.sizeBytes,
  });

  /// App 目录名（例如 `app1`）。
  final String appCode;
  final SemanticVersion version;

  /// 升级包文件名（例如 `app1-v1.2.0.zip`）。
  final String fileName;

  /// 相对总目录的路径（例如 `app1/update/app1-v1.2.0.zip`）。
  final String path;
  final int? sizeBytes;
}

/// 本 App 检查更新结果。
class UpdateCheckResult {
  const UpdateCheckResult({
    required this.currentVersion,
    required this.hasUpdate,
    required this.message,
    this.latest,
  });

  final SemanticVersion currentVersion;
  final AppRelease? latest;
  final bool hasUpdate;
  final String message;
}

/// 内测版本解锁结果。
class BetaAccessResult {
  const BetaAccessResult({required this.granted, required this.message});

  final bool granted;
  final String message;
}

/// 云盘里发现的其他系列 App（存在 `{目录}/update/{目录}-v*.zip` 才算 App）。
class RemoteApp {
  const RemoteApp({
    required this.appCode,
    required this.displayName,
    required this.latest,
    this.description = '',
    this.packageName = '',
  });

  final String appCode;
  final String displayName;
  final AppRelease latest;
  final String description;
  final String packageName;
}
