part of 'core.dart';

/// No URLs, query strings, free-form server messages, headers, source names
/// or response bodies are retained in an exported report.
class RequestTrace {
  final String method;
  final _clock = Stopwatch()..start();
  int? status, latency;
  int bytes = 0;
  String type = '';
  RequestTrace(String method)
    : method = const {'POST', 'WS'}.contains(method) ? method : 'GET';
  void receive(HttpClientResponse response) {
    status = response.statusCode;
    latency = _clock.elapsedMilliseconds;
    final mime = response.headers.contentType?.mimeType ?? '';
    type = switch (mime) {
      'text/html' => 'HTML',
      'application/json' => 'JSON',
      'application/xml' || 'text/xml' => 'XML',
      'text/plain' => 'Text',
      'application/x-mpegurl' || 'application/vnd.apple.mpegurl' => 'HLS',
      _ =>
        mime.startsWith('video/')
            ? 'Video'
            : mime.startsWith('audio/')
            ? 'Audio'
            : 'Other',
    };
  }

  J get summary => {
    'method': method,
    'status': status,
    'headersMs': latency,
    'type': type,
    'readBytes': bytes,
  };
}

enum AuditStep {
  search('搜索', '按关键词查找首个非目录条目'),
  home('首页', '获取第一页和可用分类'),
  category('分类', '抽取一个子分类或文件夹'),
  detail('详情', '检查一个样本的详情与可选线路'),
  resolve('播放地址', '解析首条线路的第一集'),
  transfer('媒体响应', '读取媒体样本，HLS 会继续读取实际分片'),
  decode('静音解码', '使用独立播放器等待首帧与进度');

  final String label, hint;
  const AuditStep(this.label, this.hint);
}

enum AuditState {
  pending('待检查'),
  running('进行中'),
  ok('已通过'),
  failed('异常'),
  skipped('已跳过'),
  cancelled('已取消');

  final String label;
  const AuditState(this.label);
}

typedef FrameSize = ({int width, int height});
typedef AuditDecoder = Future<FrameSize> Function(ResolvedMedia, RequestScope);

class AuditResult {
  final AuditState state;
  final String message;
  final int ms;
  final List<RequestTrace> requests;
  const AuditResult(
    this.state,
    this.message, {
    this.ms = 0,
    this.requests = const [],
  });
  J get _output => {
    'state': state.name,
    'ms': ms,
    'summary': message,
    'requests': [for (final request in requests) request.summary],
  };
}

class _AuditStop {
  final String message;
  final AuditState state;
  const _AuditStop(this.message, [this.state = AuditState.failed]);
}

Never _skip(String message) => throw _AuditStop(message, AuditState.skipped);

_AuditStop _auditError(Object e, AuditStep step) {
  if (e is _AuditStop) return e;
  if (e is RequestCancelled) {
    return const _AuditStop('操作已中止', AuditState.cancelled);
  }
  if (e is TimeoutException) {
    return _AuditStop(step == AuditStep.decode ? '等待画面超时' : '请求超时');
  }
  if (e is HandshakeException) return const _AuditStop('TLS 连接失败');
  if (e is SocketException) return const _AuditStop('无法连接站点');
  if (e is HttpException) {
    final code = RegExp(r'^HTTP (\d{3})$').firstMatch(e.message)?[1];
    return _AuditStop(switch (code) {
      '401' || '403' => 'HTTP $code · 未授权或地址已过期',
      '404' || '410' => 'HTTP $code · 资源不存在或已失效',
      null => 'HTTP 响应异常',
      _ => 'HTTP $code · 请求失败',
    });
  }
  if (step == AuditStep.decode) return const _AuditStop('无法解码有效画面');
  if (step == AuditStep.resolve) return const _AuditStop('播放接口未返回有效地址');
  if (step == AuditStep.transfer) return const _AuditStop('媒体为空、不是媒体或播放列表无效');
  if (e is FormatException) {
    if (e.message.contains('执行服务')) return const _AuditStop('包含动态代码，请检查执行服务');
    if (e.message.contains('未配置搜索')) {
      return const _AuditStop('未配置搜索', AuditState.skipped);
    }
    if (e.message.contains('未配置分类')) {
      return const _AuditStop('未配置分类', AuditState.skipped);
    }
    return const _AuditStop('数据格式与站点规则不匹配');
  }
  return _AuditStop(
    step == AuditStep.detail ? '未找到匹配的详情或站点不可用' : '请求失败，请检查接口与规则',
  );
}

/// A diagnostic session keeps one sample per source in memory. Each retry
/// discards dependent results so an old successful decode cannot describe
/// a newer URL. Normal browsing and its cache stay untouched.
class SiteAudit {
  final Box box;
  final J site;
  final results = <AuditStep, AuditResult>{};
  final _samples = <AuditStep, J>{};
  String _category = '';
  J? _full;
  ResolvedMedia? _media;
  bool _received = false;
  bool get failed => results.values.any((s) => s.state == AuditState.failed);
  int get totalMs => results.values.fold(0, (sum, s) => sum + s.ms);
  bool get running => results.values.any((s) => s.state == AuditState.running);
  SiteAudit(this.box, this.site);
  AuditResult result(AuditStep step) =>
      results[step] ?? const AuditResult(AuditState.pending, '');

  void reset() {
    results.clear();
    _samples.clear();
    _category = '';
    _full = null;
    _media = null;
    _received = false;
  }

  J? get _sample =>
      _samples[AuditStep.search] ??
      _samples[AuditStep.home] ??
      _samples[AuditStep.category];
  void _clearFrom(AuditStep first) {
    for (final s in AuditStep.values.skip(first.index)) {
      results.remove(s);
      _samples.remove(s);
    }
    if (first.index <= AuditStep.category.index) _category = '';
    if (first.index <= AuditStep.detail.index) _full = null;
    if (first.index <= AuditStep.resolve.index) _media = null;
    if (first.index <= AuditStep.transfer.index) _received = false;
  }

  Future<void> run({
    required RequestScope scope,
    String query = '电影',
    AuditDecoder? decoder,
    AuditStep? only,
    void Function()? changed,
    bool resume = false,
  }) async {
    if (running || scope.cancelled) return;
    if (only == null && !resume) reset();
    for (final step in only == null ? AuditStep.values : [only]) {
      if (scope.cancelled) return;
      if (resume &&
          ![
            AuditState.pending,
            AuditState.cancelled,
          ].contains(result(step).state)) {
        continue;
      }
      final previous = _sample;
      if (step.index >= AuditStep.detail.index) {
        _clearFrom(step);
      } else {
        _samples.remove(step);
        if (step == AuditStep.home) {
          results.remove(AuditStep.category);
          _samples.remove(AuditStep.category);
          _category = '';
        }
      }
      final timer = Stopwatch()..start();
      results[step] = const AuditResult(AuditState.running, '检查中…');
      changed?.call();
      final child = RequestScope(diagnostic: true);
      var state = AuditState.ok;
      String message;
      try {
        scope.listen(child.cancel);
        message = await _inspect(step, query.trim(), child, decoder);
        child.check();
      } catch (e) {
        final error = _auditError(
          scope.cancelled ? const RequestCancelled() : e,
          step,
        );
        message = error.message;
        state = error.state;
      } finally {
        child.cancel();
        scope.unlisten(child.cancel);
      }
      if (step.index < AuditStep.detail.index &&
          !identical(previous, _sample)) {
        _clearFrom(AuditStep.detail);
      }
      results[step] = AuditResult(
        state,
        message,
        ms: timer.elapsedMilliseconds,
        requests: child.traces,
      );
      changed?.call();
    }
  }

  Future<String> _inspect(
    AuditStep step,
    String query,
    RequestScope scope,
    AuditDecoder? decoder,
  ) async {
    final kind = classify(site);
    switch (step) {
      case AuditStep.search:
      case AuditStep.home:
      case AuditStep.category:
        if (step == AuditStep.search &&
            (query.isEmpty || off(site['searchable']))) {
          _skip(query.isEmpty ? '未填写关键词' : '站点已禁用搜索');
        }
        if (step == AuditStep.home &&
            kind == SiteKind.html &&
            str(site['rules']?['home']).isEmpty) {
          _skip('仅配置了搜索');
        }
        if (step == AuditStep.category && _category.isEmpty) _skip('首页没有可用分类');
        final content = await box.fetch(
          site,
          force: true,
          scope: scope,
          wd: step == AuditStep.search ? query : '',
          t: step == AuditStep.category ? _category : '',
        );
        final items = maps(content['list']);
        final sample = items.where((s) => s['folder'] != true).firstOrNull;
        if (sample != null) {
          _samples[step] = {
            'site': site,
            'vod_id': sample['vod_id'],
            'vod_name': title(sample),
          };
        }
        if (step == AuditStep.home) {
          var cats = maps(content['class']);
          if (kind == SiteKind.cms && cats.isEmpty) {
            final index = await box.fetch(
              site,
              force: true,
              scope: scope,
              categories: true,
            );
            cats = maps(index['class']);
          }
          _category = kind == SiteKind.alist
              ? str(
                  items
                      .where((v) => v['folder'] == true)
                      .firstOrNull?['vod_id'],
                )
              : categoryTree(
                      cats,
                    ).values.expand((group) => group.values).firstOrNull ??
                    '';
          if (_category.isEmpty && cats.isNotEmpty) {
            _category = str(cats.first['type_id']);
          }
          if (items.isEmpty && _category.isEmpty) {
            throw const _AuditStop('首页列表和分类均为空');
          }
          return '${items.length} 条记录 · ${cats.length} 个分类';
        }
        if (items.isEmpty) {
          throw _AuditStop(step == AuditStep.search ? '未命中，可换词复测' : '抽样分类为空');
        }
        return '${items.length} 条记录';
      case AuditStep.detail:
        final sample = _sample;
        if (sample == null) _skip('缺少可用条目');
        final detail = await box.details(sample, force: true, scope: scope);
        final groups = lines(detail);
        if (groups.isEmpty) throw const _AuditStop('详情没有可用分集');
        _full = detail;
        return '${groups.length} 条线路 · 首条 ${groups.first.episodes.length} 集';
      case AuditStep.resolve:
        if (_full == null) _skip('缺少详情或线路');
        final line = lines(_full!).first;
        final choices = <String, ResolvedMedia>{};
        final media = await box.media(
          line.episodes.first,
          null,
          _full,
          line.name,
          scope: scope,
          qualities: choices,
        );
        if (!web(media.url)) throw const _AuditStop('返回了无效的媒体链接');
        _media = media;
        return '有效 HTTP(S) 地址${choices.isEmpty ? "" : " · ${choices.length} 档画质"}';
      case AuditStep.transfer:
        if (_media == null) _skip('缺少播放地址');
        final info = await box.probeMedia(_media!, scope: scope);
        _received = true;
        final source = info.playlists > 0 ? 'HLS 分片' : '媒体样本';
        return '$source · ${info.bytes} 字节';
      case AuditStep.decode:
        if (decoder == null) _skip('未开启静音解码');
        if (_media == null || !_received) _skip('无可用媒体样本');
        final size = await decoder(_media!, scope);
        if (size.width <= 0 || size.height <= 0) {
          throw const _AuditStop('没有可见画面');
        }
        return '已出画 · ${size.width} × ${size.height}';
    }
  }

  J report(int index) => {
    'site': index,
    'adapter': classify(site).name,
    'steps': {
      for (final step in AuditStep.values) step.name: result(step)._output,
    },
  };
}

String auditExport(Iterable<SiteAudit> sessions) =>
    const JsonEncoder.withIndent('  ').convert({
      'format': 1,
      'sites': [
        for (final (index, s) in sessions.indexed)
          if (s.results.isNotEmpty) s.report(index + 1),
      ],
    });
