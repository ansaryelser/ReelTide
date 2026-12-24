part of 'main.dart';

typedef _CastTarget = ({Renderer device, String url});

class _CastDialog extends StatefulWidget {
  final _PlayerViewState host;
  const _CastDialog(this.host);
  @override
  State<_CastDialog> createState() => _CastControls();
}

class _CastControls extends State<_CastDialog> {
  final address = TextEditingController();
  _PlayerViewState get host => widget.host;
  _CastTarget? get target => host.casting;
  List<Renderer> found = [];
  RequestScope? scope;
  bool get busy => scope != null;
  String note = '仅将当前媒体地址交给你选择的设备。不会发送 Cookie、请求头或订阅配置。';
  RemotePosition? position;
  @override
  void dispose() {
    scope?.cancel();
    address.dispose();
    super.dispose();
  }

  Future<void> run(Future<void> Function(RequestScope scope) job) async {
    if (busy) return;
    final op = RequestScope();
    setState(() => scope = op);
    try {
      await job(op);
    } catch (e) {
      note = switch (e) {
        RequestCancelled() => '已取消操作',
        TimeoutException() => '设备响应超时，请检查连接',
        FormatException() when e.source == null && e.message.length < 70 =>
          e.message,
        _ => '设备暂时不可用或不支持这项操作',
      };
    } finally {
      op.cancel();
      if (mounted) setState(() => scope = null);
    }
  }

  Future<void> search() => run((scope) async {
    note = '正在查找同一网络中的 DLNA 播放设备…';
    found = await discoverRenderers(scope);
    note = found.isEmpty ? '没有发现设备。可检查电视的 DLNA 开关或手动添加。' : '选择设备后确认是否发送地址。';
  });

  Future<void> add() => run((scope) async {
    final renderer = await Renderer.inspect(address.text, scope);
    found = [renderer, ...found.where((r) => r.control != renderer.control)];
    note = '已读取设备信息，请确认名称和地址。';
  });

  Future<void> send(Renderer device) async {
    final playback = host.s;
    final id = playback.generation;
    final url = playback.url;
    if (!playback.started || !web(url)) {
      setState(() => note = '请先开始播放网络媒体');
      return;
    }
    final origin = Uri.parse(url);
    if (!await confirm(
          context,
          '将 ${origin.host} 的完整播放地址发送到「${device.name}」(${device.control.host})？地址可能包含临时签名，设备会自行访问媒体。',
        ) ||
        !mounted) {
      return;
    }
    if (!host.mounted || !playback.valid(id)) return;
    await run((scope) async {
      final time = playback.player.state.position.inSeconds;
      await device.send(url, scope);
      if (!mounted || !host.mounted) return;
      host.redraw(() => host.casting = (device: device, url: url));
      note = '设备已接受播放指令。媒体格式、网络和访问权限仍可能影响播放。';
      if (playback.valid(id)) await playback.player.pause();
      if (time > 3 && !playback.live) {
        try {
          await device.seek(time, scope);
        } catch (_) {
          note = '已发送播放指令。设备不支持从当前进度开始。';
        }
      }
    });
  }

  Future<void> status() => run((scope) async {
    final status = await target!.device.position(scope);
    if (status.uri.isNotEmpty && status.uri != target!.url) {
      note = '设备正在播放其他内容，已断开本次控制。';
      host.redraw(() => host.casting = null);
      return;
    }
    position = status;
    note = status.elapsed == null
        ? '该设备暂未报告播放进度'
        : '设备进度  ${rendererTime(status.elapsed!)}  /  ${status.duration == null ? "--:--" : rendererTime(status.duration!)}';
  });

  Future<void> stop() => run((scope) async {
    final session = target!;
    RemotePosition? last;
    try {
      last = await session.device.position(scope);
    } catch (_) {
      /* Some receivers have no position API. */
    }
    if (last != null && last.uri.isNotEmpty && last.uri != session.url) {
      host.redraw(() => host.casting = null);
      note = '设备已切换内容，已断开本次控制。';
      return;
    }
    await session.device.stop(scope);
    if (!mounted || !host.mounted) return;
    host.redraw(() => host.casting = null);
    note = '已停止投屏';
    final seconds = last?.elapsed;
    if (seconds != null &&
        seconds > 0 &&
        session.url == host.s.url &&
        !host.s.live) {
      await host.player.seek(Duration(seconds: seconds));
      note = '已停止投屏，本机进度已同步';
    }
  });

  @override
  Widget build(BuildContext context) {
    final connection = target;
    return AlertDialog(
      title: const Text('投到电视'),
      content: SizedBox(
        width: 535,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              label(note, color: grey),
              gap,
              if (busy) ...[const LinearProgressIndicator(minHeight: 2), gap],
              if (connection != null) ...[
                label(connection.device.name, bold: true, size: 17),
                label(connection.device.control.host, color: grey),
                gap,
                flow([
                  btn(
                    '继续',
                    busy
                        ? null
                        : () => run((s) async {
                            await connection.device.play(s);
                            note = '已发送播放指令';
                          }),
                    icon: Icons.play_arrow,
                  ),
                  btn(
                    '暂停',
                    busy
                        ? null
                        : () => run((s) async {
                            await connection.device.pause(s);
                            note = '已发送暂停指令';
                          }),
                    icon: Icons.pause,
                  ),
                  btn('读取进度', busy ? null : status, icon: Icons.schedule),
                  btn(
                    '停止投屏',
                    busy ? null : stop,
                    icon: Icons.stop_circle_outlined,
                  ),
                ]),
                if (position?.duration != null && position!.duration! > 0)
                  Slider(
                    value: (position!.elapsed ?? 0)
                        .clamp(0, position!.duration!)
                        .toDouble(),
                    max: position!.duration!.toDouble(),
                    onChanged: busy
                        ? null
                        : (v) => setState(
                            () => position = (
                              elapsed: v.toInt(),
                              duration: position!.duration,
                              uri: position!.uri,
                            ),
                          ),
                    onChangeEnd: (v) => run((s) async {
                      await connection.device.seek(v.toInt(), s);
                      note = '已请求跳转到 ${rendererTime(v.toInt())}';
                    }),
                  ),
                gap,
                label('关闭此面板不会停止电视播放。返回播放器后可再次打开投屏控制。', color: grey, size: 12),
              ] else ...[
                flow([
                  btn(
                    '查找局域网设备',
                    busy ? null : search,
                    primary: true,
                    icon: Icons.cast,
                  ),
                ]),
                gap,
                for (final d in found)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: Icon(Icons.tv_rounded, color: blue),
                    title: label(d.name, bold: true, max: 1),
                    subtitle: label(d.control.host, color: grey),
                    trailing: btn('投到这里', busy ? null : () => send(d)),
                  ),
                ExpansionTile(
                  title: label('手动添加设备', bold: true),
                  tilePadding: EdgeInsets.zero,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            enabled: !busy,
                            controller: address,
                            decoration: const InputDecoration(
                              labelText: '设备描述地址',
                              hintText: 'http://192.168.1.20/device.xml',
                            ),
                          ),
                        ),
                        gap,
                        btn('读取', busy ? null : add),
                      ],
                    ),
                    gap,
                  ],
                ),
                label(
                  '电视需支持 DLNA 并能直接访问播放地址。依赖专用请求头的媒体可能无法播放。',
                  size: 12,
                  color: grey,
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        if (connection != null && !busy)
          TextButton(
            onPressed: () {
              host.redraw(() => host.casting = null);
              Navigator.pop(context);
            },
            child: const Text('仅断开控制'),
          ),
        if (busy) btn('取消', () => scope?.cancel()),
        btn('关闭', () => Navigator.pop(context)),
      ],
    );
  }
}
