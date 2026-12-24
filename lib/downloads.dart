part of 'main.dart';

final saves = SaveQueue();

enum SaveState {
  waiting('等候中'),
  active('保存中'),
  done('已保存'),
  cancelled('已取消'),
  failed('未完成');

  final String label;
  const SaveState(this.label);
}

String saveIssue(Object e) {
  if (e is RequestCancelled) return '已取消';
  if (e is FileSystemException) return '无法写入文件，请检查剩余空间和文件名';
  if (e is HttpException) return '获取媒体失败，地址可能已过期';
  if (e is SocketException || e is TimeoutException) return '连接中断，请检查网络后重试';
  if (e is FormatException &&
      e.source == null &&
      e.message.length < 80 &&
      !e.message.contains('://')) {
    return e.message;
  }
  return '保存失败，请重新加载视频后重试';
}

class SaveTask {
  final String name;
  final File file;
  SavePlan? plan;
  SaveState state = SaveState.waiting;
  final scope = RequestScope();
  final finished = Completer<void>();
  SaveProgress? progress;
  String issue = '';
  SaveTask(this.name, this.file, this.plan);
  bool get busy => state == SaveState.waiting || state == SaveState.active;
}

class SaveQueue extends ChangeNotifier {
  final tasks = <SaveTask>[];
  int get active => tasks.where((e) => e.state == SaveState.active).length;
  bool get busy => tasks.any((e) => e.busy);
  SaveTask start(String name, File file, SavePlan plan) {
    if (tasks.any(
      (s) =>
          s.busy &&
          s.file.absolute.path.toLowerCase() ==
              file.absolute.path.toLowerCase(),
    )) {
      throw const FormatException('这个位置已被其他任务使用');
    }
    final task = SaveTask(name, file, plan);
    tasks.add(task);
    _pump();
    return task;
  }

  void _pump() {
    for (final task in tasks) {
      if (active >= 2) break;
      if (task.state == SaveState.waiting) {
        task.state = SaveState.active;
        unawaited(_run(task));
      }
    }
    notifyListeners();
  }

  Future<void> _run(SaveTask task) async {
    try {
      await box.saveMedia(
        task.plan!,
        task.file,
        task.scope,
        progress: (p) {
          task.progress = p;
          notifyListeners();
        },
      );
      task.state = SaveState.done;
    } catch (e) {
      task.state = task.scope.cancelled
          ? SaveState.cancelled
          : SaveState.failed;
      if (task.state == SaveState.failed) task.issue = saveIssue(e);
    } finally {
      task.scope.cancel();
      task.plan = null;
      task.finished.complete();
      _pump();
    }
  }

  void cancel(SaveTask task) {
    if (!task.busy) return;
    task.scope.cancel();
    if (task.state == SaveState.waiting) {
      task.state = SaveState.cancelled;
      task.plan = null;
      task.finished.complete();
    }
    notifyListeners();
  }

  Future<void> cancelAll() async {
    if (!busy) return;
    final pending = tasks.where((task) => task.busy).toList();
    for (final task in pending) {
      cancel(task);
    }
    await Future.wait(pending.map((e) => e.finished.future));
  }

  void dismiss(SaveTask task) {
    if (!task.busy) tasks.remove(task);
    notifyListeners();
  }
}

Widget _saveRow(BuildContext context, SaveTask task, {bool playable = false}) {
  final progress = task.progress;
  final percentage = progress?.fraction;
  final bytes = progress?.bytes ?? 0;
  final size = bytes >= 1048576
      ? '${(bytes / 1048576).toStringAsFixed(1)} MB'
      : '${bytes ~/ 1024} KB';
  return panel(
    Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(child: label(task.name, bold: true, size: 15, max: 1)),
            if (task.busy)
              btn(
                '取消保存',
                task.scope.cancelled ? null : () => saves.cancel(task),
              )
            else ...[
              if (task.state == SaveState.done) ...[
                if (playable)
                  btn(
                    '播放',
                    () => openSaved(context, task.file),
                    icon: Icons.play_arrow_rounded,
                  ),
                IconButton(
                  tooltip: '打开所在目录',
                  onPressed: () async {
                    try {
                      await Process.start('explorer.exe', [
                        task.file.parent.path,
                      ]);
                    } catch (_) {
                      toast('无法打开目录');
                    }
                  },
                  icon: const Icon(Icons.folder_outlined),
                ),
              ],
              if (playable)
                IconButton(
                  tooltip: '移除任务记录，保留文件',
                  onPressed: () => saves.dismiss(task),
                  icon: const Icon(Icons.close),
                ),
            ],
          ],
        ),
        if (task.busy) ...[
          const SizedBox(height: 8),
          LinearProgressIndicator(value: percentage, minHeight: 4),
          const SizedBox(height: 8),
        ],
        label(
          [
            task.state.label,
            if (task.issue.isNotEmpty) task.issue,
            if (bytes > 0) size,
            if (task.busy && percentage != null)
              '${(percentage * 100).toStringAsFixed(1)}%',
            if (progress != null && progress.parts > 1)
              '${progress.completed}/${progress.parts} 段',
          ].join('   ·   '),
          color: task.state == SaveState.failed ? Colors.deepOrange : grey,
          size: 12,
        ),
        const SizedBox(height: 5),
        SelectableText(
          task.file.path,
          maxLines: 2,
          style: TextStyle(fontSize: 12, color: grey),
        ),
      ],
    ),
  );
}

class _SaveDialog extends StatefulWidget {
  final ResolvedMedia media;
  final String name;
  const _SaveDialog(this.media, this.name);
  @override
  State<_SaveDialog> createState() => _SaveDialogState();
}

class _SaveDialogState extends State<_SaveDialog> {
  RequestScope? checking;
  SaveTask? task;
  String issue = '';
  @override
  void dispose() {
    checking?.cancel();
    super.dispose();
  }

  Future<void> start() async {
    final scope = RequestScope();
    setState(() {
      checking = scope;
      issue = '';
    });
    try {
      final plan = await box.prepareSave(widget.media, scope);
      if (!mounted || scope.cancelled) return;
      final name = mediaFilename(widget.name, plan.extension);
      final path = await FilePicker.platform.saveFile(
        dialogTitle: '另存为',
        fileName: name,
        type: FileType.custom,
        allowedExtensions: [plan.extension],
      );
      if (!mounted || path == null || scope.cancelled) return;
      task = saves.start(widget.name, File(path), plan);
    } catch (e) {
      issue = saveIssue(e);
    } finally {
      scope.cancel();
      if (mounted) setState(() => checking = null);
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: saves,
    builder: (c, _) => AlertDialog(
      title: const Text('保存当前视频'),
      content: SizedBox(
        width: 510,
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              if (task != null) ...[
                _saveRow(context, task!),
                gap,
                label('在「收藏与历史 → 离线文件」查看本次会话的任务和已保存视频。', size: 12, color: grey),
              ] else ...[
                label(widget.name, bold: true, max: 2),
                gap,
                label(
                  '请仅保存有权下载的内容。支持直连文件和部分未加密的 HLS 点播。使用当前画质，自动模式下取主列表第一档。已有文件不会被覆盖。',
                  color: grey,
                ),
                if (issue.isNotEmpty) ...[
                  gap,
                  label(issue, color: Colors.deepOrange),
                ],
                if (checking != null) ...[
                  gap,
                  const LinearProgressIndicator(minHeight: 3),
                  gap,
                  label('正在核对媒体格式…', color: grey),
                ],
              ],
            ],
          ),
        ),
      ),
      actions: [
        if (task == null && checking == null ||
            task?.state == SaveState.failed ||
            task?.state == SaveState.cancelled)
          btn(
            task == null ? '选择保存位置' : '重新保存',
            () {
              task = null;
              start();
            },
            primary: true,
            icon: Icons.file_download_outlined,
          ),
        btn(
          checking != null
              ? '取消'
              : task?.busy == true
              ? '后台保存'
              : '关闭',
          () => Navigator.pop(c),
        ),
      ],
    ),
  );
}

Future<void> openSaved(BuildContext context, File file) async {
  final name = file.uri.pathSegments.last;
  if (!file.isAbsolute ||
      !directExtensions.contains(name.split('.').last.toLowerCase()) ||
      !await file.exists()) {
    toast('文件不存在或格式暂不支持');
    return;
  }
  if (!context.mounted) return;
  await Navigator.push<void>(
    context,
    MaterialPageRoute(builder: (_) => Watch.file(file)),
  );
}

Future<void> openDownloads(
  BuildContext context, {
  bool inPlayer = false,
}) async {
  await Navigator.push<void>(
    context,
    MaterialPageRoute(
      builder: (c) => Scaffold(
        appBar: AppBar(
          backgroundColor: backdrop,
          title: label('离线文件', size: 19, bold: true),
          actions: [
            if (!inPlayer)
              btn('打开本地视频', () async {
                try {
                  final result = await FilePicker.platform.pickFiles(
                    type: FileType.custom,
                    allowedExtensions: directExtensions.toList(),
                  );
                  final path = result?.files.single.path;
                  if (c.mounted && path != null) await openSaved(c, File(path));
                } catch (_) {
                  toast('无法打开媒体文件');
                }
              }, icon: Icons.folder_open),
            gap,
          ],
        ),
        body: ListenableBuilder(
          listenable: saves,
          builder: (c, _) => page([
            label('任务记录仅保留在本次会话。退出会取消未完成的任务，已保存的视频仍在你选择的目录中。', color: grey),
            gap,
            if (saves.tasks.isEmpty) empty('在点播播放器中点击下载图标，选择保存位置'),
            for (final t in saves.tasks.reversed) ...[
              _saveRow(c, t, playable: !inPlayer),
              gap,
            ],
          ]),
        ),
      ),
    ),
  );
}
