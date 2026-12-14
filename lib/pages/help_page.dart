import 'package:flutter/material.dart';

import '../core/env.dart';
import '../debug/log_server.dart';

/// 说明页：手机上就能读的「怎么接电脑 / 怎么排查 / 长按怎么用」。
///
/// 特意做进 App，因为排障现场经常是「手机在手上、电脑没开或者没网」。
class HelpPage extends StatelessWidget {
  const HelpPage({super.key});

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final LogServer s = LogServer.instance;
    final String addr = s.address;

    return Scaffold(
      appBar: AppBar(title: const Text('说明')),
      body: ListView(
        padding: const EdgeInsets.all(12),
        children: <Widget>[
          _section(
            theme,
            '长按定位（最省事的用法）',
            <String>[
              '按住屏幕上任何一个控件 3 秒 → 它的文字进剪贴板（走系统复制）。',
              '按住 5 秒 → 控件类型、文字、尺寸、父级链打成日志，并复制到剪贴板。',
              '把剪贴板里那段直接粘给 AI，它按里面的文字去 lib/ 里搜，就能精确定位到源码。',
              '不用再跟 AI 描述「左上角那个蓝色按钮下面第二行」这种位置。',
              '不想要可以在「调试」页关掉长按定位。',
            ],
          ),
          _section(
            theme,
            '这套日志怎么走',
            <String>[
              '手机 App 里所有日志先进「总线」（内存里留最近 3000 行）。',
              '总线同时喂两个出口：手机上的日志页 + TCP 服务（当前端口 ${s.port}）。',
              '手机每 3 秒往局域网广播一次「我在 $addr」，电脑靠这个自动找到手机。',
              '手机是服务端、电脑是客户端 —— 手机不用知道电脑 IP，换电脑不用改配置。',
              '端口被占用会自动往上换一个，广播里带的是实际端口，电脑跟着走。',
            ],
          ),
          _section(
            theme,
            '电脑端怎么接（不用数据线）',
            <String>[
              '① 手机和电脑连同一个 WiFi。',
              '② 电脑上双击 tools\\看日志.bat。',
              '③ 看到「发现设备」+ 设备信息就通了；之后每一行日志实时显示。',
              '④ 找不到时先扫网段：python tools\\logview.py --scan',
              '⑤ 还不行就直接指名：python tools\\logview.py $addr',
            ],
          ),
          _section(
            theme,
            '连不上，按这个顺序查',
            <String>[
              '手机没连 WiFi / 连的是 5G 而电脑在另一个网段 → 看调试页有没有 IP。',
              '路由器开了「AP 隔离」（访客网络常见）→ UDP 广播过不来，用 --scan 或直连 IP。',
              '电脑有防火墙弹窗 → 允许 Python 访问「专用网络」。',
              '公司网络禁止内网互访 → 用一个手机热点，两台都连它，最省事。',
              '想彻底绕开广播：编译时加 --dart-define=BEACON_HOSTS=电脑IP。',
            ],
          ),
          _section(
            theme,
            'adb 还要不要学',
            <String>[
              '要，但只在一种情况：看「App 崩溃、被系统杀掉、权限被拒」这类系统级问题。',
              '日常调试（打印、看流程、看时序）用局域网日志就够了，比 adb 快也不挑线。',
              '现在 tools\\装adb.bat 会自动下载安装，tools\\看日志.bat 也会自动找它。',
              '要抓系统崩溃栈：双击 tools\\查看系统日志.bat。',
              'Android 11 以上还能「无线调试」，连数据线都省了，详见 docs\\调试手册.md。',
            ],
          ),
          _section(
            theme,
            '以后写代码怎么打日志',
            <String>[
              "L.i('NET', '连上 192.168.1.9');   // 普通信息",
              "L.w('NET', '重连第 3 次');         // 可疑但不致命",
              "L.e('AUDIO', '解码失败', e, st);   // 错误，带异常和堆栈",
              'tag 用 3~6 个大写字母，电脑端一眼能看出是哪一层在说话。',
              '别用 print：print 只能进系统控制台，不插线看不到。',
            ],
          ),
          const SizedBox(height: 8),
          Text(
            'v${Env.version} · 构建 ${Env.buildTag} · 分支 ${Env.branch} · ${Env.modeName}',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 11, color: theme.colorScheme.outline),
          ),
        ],
      ),
    );
  }

  Widget _section(ThemeData theme, String title, List<String> lines) {
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text(
              title,
              style: theme.textTheme.titleSmall?.copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 8),
            for (final String line in lines)
              Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Text(
                  line,
                  style: line.startsWith('L.') || line.startsWith('    ')
                      ? const TextStyle(fontFamily: 'monospace', fontSize: 12)
                      : const TextStyle(fontSize: 13, height: 1.4),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
