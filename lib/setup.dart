part of 'main.dart';

/// A standalone first-run screen. No subscription is opened before setup.
class PlayerSetup extends StatefulWidget {
  const PlayerSetup(this.runtime, this.onReady, {super.key});
  final PlayerRuntime runtime;
  final Future<void> Function() onReady;

  @override
  State<PlayerSetup> createState() => _PlayerSetupState();
}

class _PlayerSetupState extends State<PlayerSetup> {
  bool busy = false;
  String stage = '', error = '';
  double fraction = 0;

  Future<void> install() async {
    if (busy) return;
    setState(() {
      error = '';
      busy = true;
      fraction = 0;
      stage = '准备下载';
    });
    try {
      await widget.runtime.install((text, value) {
        if (!mounted || stage == text && value - fraction < .005) return;
        setState(() {
          stage = text;
          fraction = value;
        });
      });
      if (mounted) await widget.onReady();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        busy = false;
        error = switch (e) {
          FileSystemException() => '无法写入文件，请将应用解压到可写目录。',
          ProcessException() => '无法解压组件。请安装 7-Zip 后重试，或按 START-HERE.txt 离线安装。',
          FormatException() => '组件校验失败，已停止安装。请重新下载。',
          _ => '无法下载组件，请检查 GitHub 连接后重试，或参考包内的离线安装说明。',
        };
      });
    }
  }

  @override
  Widget build(BuildContext context) => MaterialApp(
    debugShowCheckedModeBanner: false,
    title: '映潮 ReelTide',
    theme: ThemeData(
      fontFamily: 'Microsoft YaHei UI',
      colorScheme: ColorScheme.fromSeed(
        seedColor: blue,
      ).copyWith(primary: blue),
      scaffoldBackgroundColor: const Color(0xfff5f8fc),
    ),
    home: Scaffold(
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: SizedBox(
            width: 490,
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
                  const SizedBox(height: 26),
                  label('准备播放组件', size: 24, bold: true),
                  const SizedBox(height: 8),
                  label(
                    '首次使用需要从 GitHub 下载 libmpv 和 ANGLE（约 14 MB）。应用会校验 SHA-256，并将缺少的文件放入当前目录。',
                    color: grey,
                    size: 14,
                  ),
                  const SizedBox(height: 24),
                  if (busy) ...[
                    Row(
                      children: [
                        Expanded(child: label(stage, color: blue)),
                        label('${(fraction * 100).floor()}%', color: grey),
                      ],
                    ),
                    const SizedBox(height: 10),
                    LinearProgressIndicator(
                      value: fraction,
                      borderRadius: BorderRadius.circular(8),
                    ),
                  ] else ...[
                    if (error.isNotEmpty) ...[
                      label(error, color: Colors.red.shade800),
                      gap,
                    ],
                    Row(
                      children: [
                        FilledButton.icon(
                          onPressed: install,
                          icon: const Icon(Icons.download_rounded, size: 19),
                          label: Text(error.isEmpty ? '下载并继续' : '重试'),
                        ),
                        gap,
                        TextButton(
                          onPressed: () => SystemNavigator.pop(),
                          child: const Text('退出'),
                        ),
                      ],
                    ),
                  ],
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
