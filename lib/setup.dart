part of 'main.dart';

/// Only a damaged or incomplete installation should show this screen.
class PlayerRepair extends StatefulWidget {
  const PlayerRepair(this.message, this.onRetry, {super.key});
  final String message;
  final Future<void> Function() onRetry;

  @override
  State<PlayerRepair> createState() => _PlayerRepairState();
}

class _PlayerRepairState extends State<PlayerRepair> {
  bool busy = false;

  Future<void> retry() async {
    if (busy) return;
    setState(() => busy = true);
    try {
      await widget.onRetry();
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => MaterialApp(
    debugShowCheckedModeBanner: false,
    title: '映潮 ReelTide',
    theme: ThemeData(
      fontFamily: 'Microsoft YaHei UI',
      colorScheme: ColorScheme.fromSeed(seedColor: blue),
      scaffoldBackgroundColor: const Color(0xfff5f8fc),
    ),
    home: Scaffold(
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: SizedBox(
            width: 510,
            child: panel(
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    children: [
                      const CustomPaint(
                        size: Size.square(36),
                        painter: TideMark(),
                      ),
                      const SizedBox(width: 12),
                      label('映潮 ReelTide', bold: true, size: 18),
                    ],
                  ),
                  const SizedBox(height: 24),
                  label('播放组件无法启动', size: 24, bold: true),
                  gap,
                  SelectableText(widget.message, style: TextStyle(color: grey)),
                  gap,
                  label(
                    '播放组件已包含在便携包中。请将整个 ZIP 解压到新的可写目录，再运行其中的 ReelTide.exe。若已在当前目录补齐文件，可直接重试。',
                    size: 14,
                  ),
                  const SizedBox(height: 24),
                  Row(
                    children: [
                      FilledButton.icon(
                        onPressed: busy ? null : retry,
                        icon: const Icon(Icons.refresh, size: 19),
                        label: Text(busy ? '正在检查' : '重试'),
                      ),
                      gap,
                      TextButton(
                        onPressed: () => SystemNavigator.pop(),
                        child: const Text('退出'),
                      ),
                    ],
                  ),
                ],
              ),
              pad: 32,
            ),
          ),
        ),
      ),
    ),
  );
}
