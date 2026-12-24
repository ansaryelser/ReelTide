part of 'main.dart';

Future<void> openDevices(
  BuildContext context,
  VoidCallback refresh, {
  J? site,
}) => Navigator.push<void>(
  context,
  MaterialPageRoute(builder: (_) => _Devices(refresh, site)),
);

class _Devices extends StatefulWidget {
  final VoidCallback refresh;
  final J? site;
  const _Devices(this.refresh, this.site);
  @override
  State<_Devices> createState() => _DeviceManager();
}

class _DeviceManager extends State<_Devices> {
  final url = TextEditingController(text: 'http://127.0.0.1:7816/v1');
  final code = TextEditingController();
  late String selection =
      widget.site == null || classify(widget.site!) == SiteKind.paired
      ? ''
      : str(widget.site!['uid']);
  bool search = false, home = false;
  RequestScope? pending;
  bool get busy => pending != null;
  String message = '';
  List<J> get candidates => box.unpairedSites
      .where(
        (s) =>
            [SiteKind.script, SiteKind.rules].contains(classify(s)) &&
            !box.devices.any((g) => g.siteId == s['uid']),
      )
      .toList();

  @override
  void dispose() {
    pending?.cancel();
    url.dispose();
    code.dispose();
    super.dispose();
  }

  Future<void> work(Future<void> Function(RequestScope) action) async {
    if (busy) return;
    final scope = RequestScope();
    setState(() {
      message = '';
      pending = scope;
    });
    try {
      await action(scope);
      if (mounted) widget.refresh();
    } catch (e) {
      if (mounted && !scope.cancelled) {
        message =
            e is HttpException &&
                (e.message == 'HTTP 401' || e.message == 'HTTP 403')
            ? '配对码错误或已失效，请在服务端查看新的配对码'
            : e is FormatException && e.source == null
            ? e.message
            : e is TimeoutException
            ? '设备无响应，请重试'
            : e is HandshakeException
            ? '证书验证失败，请确认证书和地址'
            : '无法连接，请检查服务地址、协议和网络';
      }
    } finally {
      scope.cancel();
      if (mounted) setState(() => pending = null);
    }
  }

  Future<void> pair() async {
    final uid = selection;
    final bind = candidates.where((s) => s['uid'] == uid).firstOrNull;
    if (uid.isNotEmpty && bind == null) {
      setState(() => message = '请重新选择要绑定的站点');
      return;
    }
    final address = url.text.trim(), secret = code.text.trim();
    final target = bind == null ? '独立站点' : '站点「${bind["name"]}」';
    if (!await confirm(
          context,
          '连接 $address 作为$target？仅在本次运行期间授权。${search ? "聚合搜索也会将关键词发送给此服务。" : "不会参与聚合搜索。"}',
        ) ||
        !mounted) {
      return;
    }
    await work((scope) async {
      final grant = await box.pairDevice(
        address,
        secret,
        bind: bind,
        scope: scope,
        searchable: search,
        addHome: home,
      );
      if (!mounted || scope.cancelled) {
        await box.unpairDevice(grant);
        return;
      }
      selection = '';
      code.clear();
      toast('已连接「${grant.name}」');
    });
  }

  Widget connection(DeviceGrant grant) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: panel(
      Row(
        children: [
          Icon(Icons.link_rounded, color: blue),
          gap,
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                label(grant.name, bold: true, size: 15, max: 1),
                label(
                  [
                    grant.address.host,
                    grant.engine,
                    if (grant.revision.isNotEmpty) grant.revision,
                  ].join('   ·   '),
                  color: grey,
                  size: 12,
                  max: 1,
                ),
                label(
                  grant.standalone
                      ? '本次会话 · 独立站点'
                      : '本次会话 · 已绑定${box.unpairedSites.where((s) => s["uid"] == grant.siteId).firstOrNull?["name"]}',
                  size: 12,
                  max: 1,
                ),
              ],
            ),
          ),
          gap,
          if (grant.actions.contains('reload'))
            IconButton(
              tooltip: '重新加载',
              icon: const Icon(Icons.refresh),
              onPressed: busy
                  ? null
                  : () => work((scope) async {
                      await box.reloadDevice(grant, scope);
                      if (mounted) toast('已刷新服务和缓存');
                    }),
            ),
          btn('断开', busy ? null : () => work((_) => box.unpairDevice(grant))),
        ],
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final options = candidates;
    return Scaffold(
      appBar: AppBar(title: const Text('配对服务'), backgroundColor: backdrop),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 820),
          child: ListView(
            padding: const EdgeInsets.fromLTRB(24, 8, 24, 32),
            children: [
              for (final g in box.devices) connection(g),
              panel(
                Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    label('连接本机或局域网设备', bold: true, size: 17),
                    const SizedBox(height: 6),
                    label(
                      '先在可信设备上手动启动配套服务。仅连接你信任的服务，配对码不落盘。配对后只发送对应操作的关键词、分类、条目和分集标识。',
                      color: grey,
                    ),
                    gap,
                    DropdownButtonFormField<String>(
                      key: ValueKey(selection),
                      initialValue: options.any((s) => s['uid'] == selection)
                          ? selection
                          : '',
                      isExpanded: true,
                      decoration: const InputDecoration(labelText: '连接方式'),
                      items: [
                        const DropdownMenuItem(
                          value: '',
                          child: Text('作为独立站点'),
                        ),
                        for (final s in options)
                          DropdownMenuItem(
                            value: str(s['uid']),
                            child: label('绑定 · ${s["name"]}', max: 1),
                          ),
                      ],
                      onChanged: busy
                          ? null
                          : (v) => setState(() => selection = v ?? ''),
                    ),
                    gap,
                    TextField(
                      controller: url,
                      onChanged: (_) {
                        if (code.text.isNotEmpty) {
                          code.clear();
                          setState(() => message = '地址已更改，请重新输入配对码');
                        }
                      },
                      enabled: !busy,
                      decoration: const InputDecoration(
                        labelText: '服务地址',
                        helperText: '局域网使用 HTTPS 或 WSS。本机回环地址也可用 HTTP 或 WS。',
                      ),
                    ),
                    gap,
                    TextField(
                      controller: code,
                      enabled: !busy,
                      obscureText: true,
                      enableSuggestions: false,
                      autocorrect: false,
                      decoration: const InputDecoration(labelText: '一次性配对码'),
                    ),
                    const SizedBox(height: 8),
                    CheckboxListTile(
                      contentPadding: EdgeInsets.zero,
                      title: label('允许参与搜索，向设备发送关键词'),
                      value: search,
                      onChanged: busy
                          ? null
                          : (v) => setState(() => search = v!),
                    ),
                    if (selection.isEmpty)
                      CheckboxListTile(
                        contentPadding: EdgeInsets.zero,
                        title: label('在首页展示此设备的推荐内容'),
                        value: home,
                        onChanged: busy
                            ? null
                            : (v) => setState(() => home = v!),
                      ),
                    if (message.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 12),
                        child: label(message, color: Colors.deepOrange),
                      ),
                    flow([
                      if (busy) ...[
                        const SizedBox.square(
                          dimension: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        ),
                        btn('取消', () => pending?.cancel()),
                      ] else
                        btn('确认配对', pair, icon: Icons.link, primary: true),
                    ]),
                  ],
                ),
              ),
              gap,
              label(
                '配套工具只运行由服务端操作者指定的本地文件。订阅不会自动安装、运行或更新任何脚本。修改绑定配置或退出应用后需要重新授权。',
                size: 12,
                color: grey,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
