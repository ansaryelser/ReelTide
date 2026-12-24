import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'runner.dart';

final _random = Random.secure();
String _code(int bytes) => base64Url
    .encode(List.generate(bytes, (_) => _random.nextInt(256)))
    .replaceAll('=', '');

bool localNetwork(InternetAddress ip) {
  if (ip.isLoopback) return true;
  final b = ip.rawAddress;
  if (b.length == 16) return b.first & 0xfe == 0xfc;
  return b[0] == 10 ||
      b[0] == 192 && b[1] == 168 ||
      b[0] == 172 && b[1] >= 16 && b[1] <= 31;
}

class _Session {
  final expiry = DateTime.now().add(const Duration(hours: 12));
  final requests = <Completer<void>>{};
  void close() {
    for (final task in requests.toList()) {
      if (!task.isCompleted) task.complete();
    }
    requests.clear();
  }
}

class DeviceServer {
  final LocalProvider provider;
  final String name;
  final String Function() _newCode;
  final _sessions = <String, _Session>{};
  late final HttpServer _server;
  String _pair = '';
  DateTime expires = DateTime.now();
  int busy = 0, _connections = 0;
  DeviceServer(this.provider, this.name, this._newCode);
  int get port => _server.port;

  Future<void> start(
    InternetAddress ip,
    int port, {
    SecurityContext? tls,
  }) async {
    if (!localNetwork(ip) || !ip.isLoopback && tls == null) {
      throw const FormatException('Use a private IP and TLS for LAN access.');
    }
    if (name.isEmpty || name.length > 100) {
      throw const FormatException('Invalid service name.');
    }
    await provider.approve();
    _server = tls == null
        ? await HttpServer.bind(ip, port)
        : await HttpServer.bindSecure(ip, port, tls);
    _server.idleTimeout = const Duration(seconds: 10);
    _server.listen(_handle, onError: (Object _) {});
    rotate();
  }

  void rotate() {
    _pair = _newCode();
    expires = DateTime.now().add(const Duration(minutes: 5));
  }

  Future<void> close() async {
    _pair = '';
    for (final session in _sessions.values) {
      session.close();
    }
    _sessions.clear();
    provider.stop();
    await _server.close(force: true);
  }

  Json _params(String method, dynamic value) {
    if (value is! Json) throw const BridgeError('invalid');
    String field(String key, {int limit = 8192}) {
      final item = value[key];
      if (item is! String || item.length > limit || item.contains('\x00')) {
        throw const BridgeError('invalid');
      }
      return item;
    }

    final page = value['page'] ?? 1;
    if (page is! int || page < 1 || page > 1000000) {
      throw const BridgeError('invalid');
    }
    return {
      if (['home', 'category', 'search'].contains(method)) 'page': page,
      if (method == 'home') 'categories': value['categories'] == true,
      if (method == 'search') 'keyword': field('keyword', limit: 512),
      if (['category', 'detail', 'play'].contains(method)) 'id': field('id'),
      if (method == 'play') 'flag': field('flag', limit: 512),
    };
  }

  Future<Json> _process(
    String auth,
    String text,
    Completer<void> cancel,
  ) async {
    final req = jsonDecode(text);
    if (req is! Json || req['version'] != 1 || req['method'] is! String) {
      throw const BridgeError('invalid');
    }
    final method = req['method'] as String;
    if (method == 'pair') {
      if (auth != _pair || _pair.isEmpty || DateTime.now().isAfter(expires)) {
        throw const BridgeError('auth');
      }
      if (_sessions.length >= 8) throw const BridgeError('busy');
      final token = _code(32);
      _sessions[token] = _Session();
      rotate();
      return {
        'session': token,
        'name': name,
        'engine': provider.kind,
        'id': provider.identifier,
        'revision': provider.revision,
        'actions': [...operations, 'reload'],
      };
    }
    final session = _sessions[auth];
    if (session == null) throw const BridgeError('auth');
    if (method == 'revoke') {
      _sessions.remove(auth)?.close();
      return {};
    }
    if (method == 'reload') {
      await provider.check();
      return {'revision': provider.revision};
    }
    if (!operations.contains(method)) throw const BridgeError('unsupported');
    if (busy >= 3) throw const BridgeError('busy');
    final args = _params(method, req['params']);
    busy++;
    session.requests.add(cancel);
    try {
      final result = await provider.call(method, args, cancel: cancel.future);
      if (cancel.isCompleted) throw const BridgeError('cancelled');
      return result;
    } finally {
      busy--;
      session.requests.remove(cancel);
    }
  }

  Future<void> _handle(HttpRequest req) async {
    final res = req.response;
    res.headers.set('Cache-Control', 'no-store');
    res.persistentConnection = false;
    final socketRequest = WebSocketTransformer.isUpgradeRequest(req);
    final credential = req.headers['authorization']?.firstOrNull ?? '';
    final auth = credential.startsWith('Bearer ')
        ? credential.substring(7)
        : '';
    final now = DateTime.now();
    _sessions.removeWhere((key, session) {
      if (now.isBefore(session.expiry)) return false;
      session.close();
      return true;
    });
    if (req.uri.path != '/v1' ||
        req.uri.hasQuery ||
        req.headers['origin'] != null ||
        (!socketRequest && req.method != 'POST') ||
        _connections >= 16 ||
        auth.isEmpty ||
        (auth != _pair && !_sessions.containsKey(auth))) {
      res.statusCode = 403;
      try {
        await res.close();
      } catch (_) {}
      return;
    }
    _connections++;
    final cancel = Completer<void>();
    void stop() {
      if (!cancel.isCompleted) cancel.complete();
    }

    WebSocket? socket;
    StreamSubscription? stream;
    Future<String> receive() async {
      if (socketRequest) {
        socket = await WebSocketTransformer.upgrade(
          req,
          compression: CompressionOptions.compressionOff,
        );
        final first = Completer<String>();
        stream = socket!.listen(
          (data) {
            if (data is String && data.length <= 65536 && !first.isCompleted) {
              first.complete(data);
            } else {
              stop();
              if (!first.isCompleted) {
                first.completeError(const BridgeError('invalid'));
              }
            }
          },
          onDone: stop,
          onError: (_) => stop(),
        );
        return first.future;
      }
      unawaited(res.done.then((_) => stop(), onError: (_) => stop()));
      final body = BytesBuilder(copy: false);
      await for (final chunk in req) {
        body.add(chunk);
        if (body.length > 65536) throw const BridgeError('limit');
      }
      return utf8.decode(body.takeBytes());
    }

    try {
      Json reply;
      try {
        final text = await receive().timeout(const Duration(seconds: 5));
        if (cancel.isCompleted) return;
        reply = {
          'version': 1,
          'ok': true,
          'result': await _process(auth, text, cancel),
        };
      } catch (e) {
        reply = {
          'version': 1,
          'ok': false,
          'error': e is BridgeError ? e.code : 'invalid',
        };
      }
      if (socket != null) {
        socket!.add(jsonEncode(reply));
      } else {
        res.headers.contentType = ContentType.json;
        res.write(jsonEncode(reply));
      }
    } catch (_) {
      // A disconnected client must not terminate the host or disclose request data.
    } finally {
      _connections--;
      stop();
      try {
        if (socket != null) {
          await socket!.close().timeout(const Duration(seconds: 2));
          await stream?.cancel();
        } else {
          await res.close();
        }
      } catch (_) {}
    }
  }
}

Future<void> main(List<String> args) async {
  const usage = '''ReelTide companion · run only code you personally trust.
Plugins run with your OS account permissions. Use a restricted account or VM.
  --plugin <local.js|local.py|local.jar> --trust-local-code
  [--class package.Provider] [--config text-file] [--runtime interpreter]
  [--name label] [--listen 127.0.0.1] [--port 7816] [--cert chain.pem --key private.pem]
Commands: p = new pairing code, r = approve edited files, q = stop''';
  if (!args.contains('--trust-local-code') ||
      !args.contains('--plugin') ||
      args.contains('--help')) {
    stdout.writeln(usage);
    return;
  }
  String option(String name, [String fallback = '']) {
    final i = args.indexOf('--$name');
    if (i < 0) return fallback;
    if (i + 1 >= args.length || args[i + 1].startsWith('--')) {
      throw const FormatException('Missing option value.');
    }
    return args[i + 1];
  }

  try {
    final path = File(option('plugin')).absolute;
    final config = option('config');
    final folder = Platform.script.path.endsWith('.dart')
        ? File.fromUri(Platform.script).parent
        : File(Platform.resolvedExecutable).parent;
    final provider = LocalProvider(
      path,
      Directory('${folder.path}/hosts'),
      entry: option('class'),
      runtime: option('runtime'),
      config: config.isEmpty ? null : File(config).absolute,
    );
    final address = InternetAddress.tryParse(option('listen', '127.0.0.1'));
    if (address == null) {
      throw const FormatException('Specify a literal loopback or LAN IP.');
    }
    final cert = option('cert');
    final tls = cert.isEmpty
        ? null
        : (SecurityContext()
            ..useCertificateChain(cert)
            ..usePrivateKey(option('key')));
    final server = DeviceServer(
      provider,
      option('name', path.uri.pathSegments.last),
      () {
        final value = _code(18);
        stdout.writeln('Pair once within 5 minutes: $value');
        return value;
      },
    );
    await server.start(address, int.parse(option('port', '7816')), tls: tls);
    stdout.writeln('ReelTide · ${provider.kind} · ${provider.revision}');
    stdout.writeln(
      Uri(
        scheme: tls == null ? 'http' : 'https',
        host: address.address,
        port: server.port,
        path: '/v1',
      ),
    );
    stdout.writeln('p = new code | r = trust revised files | q = stop');
    try {
      await for (final line
          in stdin.transform(utf8.decoder).transform(const LineSplitter())) {
        switch (line.trim()) {
          case 'p':
            server.rotate();
          case 'r':
            await provider.approve();
            stdout.writeln('Approved local revision ${provider.revision}');
          case 'q':
            return;
        }
      }
    } finally {
      await server.close();
    }
  } catch (e) {
    stderr.writeln(
      e is FormatException
          ? e.message
          : 'Unable to start service. Check files, permissions, runtime, TLS and port.',
    );
    exitCode = 1;
  }
}
