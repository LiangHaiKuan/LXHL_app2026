import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'common/common_services.dart';
import 'common/quota/quota_toast.dart';
import 'common/update/update_page.dart';
import 'core/app_info.dart';
import 'core/common_binding.dart';
import 'core/platform_config.dart';
import 'data/api_client.dart';
import 'data/record_store.dart';
import 'debug/debug_base.dart';
import 'pages/aging_page.dart';
import 'pages/c3_test_page.dart';
import 'pages/debug_page.dart';
import 'pages/more_page.dart';
import 'pages/ship_page.dart';
import 'scan_input/scan_input.dart';
import 'services/csv_auto_export.dart';
import 'services/csv_export.dart';
import 'widgets/version_dialog.dart';

/// 调试基座参数（跟 pubspec 保持一致）。
///
/// `lib/debug/` 是独立模块，不认识本项目的任何东西 —— 名字、版本、分支
/// 全靠这里传进去。换项目时把 `lib/debug/` 整个文件夹拷走，只改
/// `core/app_info.dart` 里的几个常量。
void main() {
  runZonedGuarded(
    () async {
      WidgetsFlutterBinding.ensureInitialized();
      // 通用基础模块先绑定本 App 云盘目录（C3-4G），再启动其它逻辑。
      bindCommonServices();
      // 统一 CSV 输出目录登记到自动上传库（云端导出写完立刻上传，启动时补传）。
      await CsvExport.registerOutputDirectory();
      // CSV 自动导出队列：恢复上次未导出的待导出数据，满 20 条/满 1 小时自动导出。
      await CsvAutoExport.instance.init();

      await DebugBase.start(
        appId: kAppId,
        appName: kAppName,
        appVersion: kAppVersion,
        branch: const String.fromEnvironment('BRANCH',
            defaultValue: 'C3-4G量产工具'),
        buildTag: const String.fromEnvironment('BUILD_TAG', defaultValue: '0'),
        modeName: kReleaseMode ? 'release' : 'debug',
        // 日志通道默认开；要给客户出「安静包」时加 --dart-define=LOG_IN_RELEASE=false
        enabled: kDebugMode ||
            const bool.fromEnvironment('LOG_IN_RELEASE', defaultValue: true),
        installClickTracer: true,
        installLocator: true,
        // 心跳每秒一条太吵，默认关
        // startHeartbeat: true,
      );

      L.i('BOOT', '启动 $kAppName v$kAppVersion');
      L.i('COMMON', '通用模块云盘目录：${CommonServices.instance.config.appCode}');
      if (DebugBase.running) {
        L.i('NET', '日志通道就绪：${DebugBase.address}（电脑端日志工具可直接连）');
      } else {
        L.w('BOOT', '日志通道未开启');
      }

      ScanInput.config.load();
      ScanInput.codeLists.load();
      await RecordStore.instance.load();
      // 平台列表必须在构造 ApiClient 之前加载：ApiClient 会按它建立各个平台会话。
      await PlatformStore.instance.load();
      runApp(const C3App());
    },
    (Object error, StackTrace stack) {
      L.e('zone', '未捕获异常：$error\n$stack');
    },
  );
}

class C3App extends StatelessWidget {
  const C3App({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'C3-4G量产工具',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: Colors.blue),
        useMaterial3: true,
      ),
      home: const HomeShell(),
    );
  }
}

class HomeShell extends StatefulWidget {
  const HomeShell({super.key});

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> {
  late ApiClient _api = ApiClient();
  int _index = 0;
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    L.i('APP', 'C3-4G量产工具启动');
    _login();
    // 软件更新：App 启动时每天最多自动检查 1 次（检查自己是否有新版本）。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _autoCheckUpdate();
      // 启动浮窗：坚果云盘本月剩余上传/下载流量（显示 2 秒自动消失，不阻塞）。
      if (mounted) {
        showCloudQuotaToast(context, CommonServices.instance.cloudQuota);
      }
    });
  }

  Future<void> _autoCheckUpdate() async {
    try {
      final result = await CommonServices.instance.update.autoCheckDaily();
      if (!mounted || result == null || !result.hasUpdate) return;
      final latest = result.latest;
      if (latest == null) return;
      // 有新版本：拉一次更新记录（404/空/失败显示「暂无更新说明」，不阻断更新）。
      var changelog = '';
      try {
        changelog = await CommonServices.instance.update.fetchChangelog();
      } catch (_) {
        changelog = '';
      }
      if (!mounted) return;
      final notes = changelog.trim().isEmpty ? '暂无更新说明' : changelog;
      final go = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('发现新版本'),
          content: SizedBox(
            width: double.maxFinite,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '当前 v${result.currentVersion}，云端最新 v${latest.version}。\n是否现在去更新？',
                ),
                const SizedBox(height: 10),
                const Text(
                  '更新内容',
                  style: TextStyle(fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 4),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 240),
                  child: SingleChildScrollView(
                    child: SelectableText(
                      notes,
                      style: const TextStyle(fontSize: 13, height: 1.5),
                    ),
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('稍后'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(ctx).pop(true),
              child: const Text('去更新'),
            ),
          ],
        ),
      );
      if (!mounted || go != true) return;
      await Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => UpdatePage(services: CommonServices.instance),
        ),
      );
    } catch (e) {
      L.w('UPDATE', '每日自动检查更新失败：$e');
    }
  }

  Future<void> _login() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      await _api.login();
      if (mounted) setState(() => _loading = false);
    } catch (e) {
      L.e('APP', '登录失败：$e');
      if (mounted) {
        setState(() {
          _loading = false;
          _error = '$e';
        });
      }
    }
  }

  /// 平台配置被修改后调用：重建 ApiClient（会话/令牌全部重建）并重新登录。
  Future<void> _reloadPlatforms() async {
    _api.close();
    _api = ApiClient();
    await _login();
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _api.close();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const Scaffold(
        body: Center(child: CircularProgressIndicator()),
      );
    }
    if (_error != null) {
      return Scaffold(
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.cloud_off, size: 56, color: Colors.red),
                const SizedBox(height: 12),
                const Text('平台登录失败', style: TextStyle(fontWeight: FontWeight.w500)),
                const SizedBox(height: 8),
                Text(_error!, textAlign: TextAlign.center),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  children: [
                    FilledButton(onPressed: _login, child: const Text('重试登录')),
                    OutlinedButton(
                      onPressed: () => setState(() {
                        _error = null;
                        _loading = false;
                      }),
                      child: const Text('先去平台管理'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      );
    }

    final pages = [
      C3TestPage(api: _api),
      AgingPage(api: _api),
      ShipPage(api: _api),
      MorePage(api: _api, onPlatformsChanged: _reloadPlatforms),
    ];
    final enabled = PlatformStore.instance.enabledPlatforms;
    final platformLabel = enabled.isEmpty
        ? '未配置平台'
        : enabled.length == 1
            ? enabled.first.displayName
            : '${enabled.length} 个平台自动切换';
    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text('C3-4G量产工具', style: TextStyle(fontSize: 18)),
            Text(platformLabel,
                style: const TextStyle(fontSize: 11, fontWeight: FontWeight.normal)),
          ],
        ),
        backgroundColor: Theme.of(context).colorScheme.inversePrimary,
        // 右上角固定三个点：调试 + 版本。
        // 放 AppBar 里而不是页面里，四个 tab 切来切去它都固定在右上角。
        actions: [
          PopupMenuButton<String>(
            icon: const Icon(Icons.more_vert),
            tooltip: '调试与版本',
            onSelected: (value) {
              if (value == 'debug') {
                Navigator.of(context).push(
                  MaterialPageRoute(builder: (_) => const DebugPage()),
                );
              } else if (value == 'version') {
                showVersionDialog(context);
              }
            },
            itemBuilder: (_) => const [
              PopupMenuItem<String>(
                value: 'debug',
                child: Row(
                  children: [
                    Icon(Icons.bug_report, size: 20),
                    SizedBox(width: 12),
                    Text('调试'),
                  ],
                ),
              ),
              PopupMenuItem<String>(
                value: 'version',
                child: Row(
                  children: [
                    Icon(Icons.info_outline, size: 20),
                    SizedBox(width: 12),
                    Text('版本'),
                  ],
                ),
              ),
            ],
          ),
        ],
      ),
      body: SafeArea(child: IndexedStack(index: _index, children: pages)),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _index,
        onDestinationSelected: (i) => setState(() => _index = i),
        labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
        destinations: const [
          NavigationDestination(icon: Icon(Icons.memory), label: 'PCB测试'),
          NavigationDestination(icon: Icon(Icons.science_outlined), label: '老化验收'),
          NavigationDestination(icon: Icon(Icons.local_shipping_outlined), label: '发货'),
          NavigationDestination(icon: Icon(Icons.more_horiz), label: '更多'),
        ],
      ),
    );
  }
}
