import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' show sha256;

typedef Json = Map<String, dynamic>;

const operations = {'home', 'category', 'search', 'detail', 'play'};

class BridgeError implements Exception {
  final String code;
  const BridgeError(this.code);
  @override
  String toString() => code;
}

/// The server owns the file, interpreter and initialization text. No part of
/// this command line is read from an HTTP message or imported subscription.
class LocalProvider {
  final File file;
  final File? config;
  final Directory hosts;
  final String entry, runtime;
  final Duration deadline;
  final _children = <Process>{};
  String _approved = '';
  String get revision => _approved.substring(0, 12);
  String get kind => switch (file.path.toLowerCase().split('.').last) {
    'js' || 'mjs' || 'cjs' => 'JavaScript',
    'py' => 'Python',
    'jar' => 'Java',
    _ => throw const FormatException('Please select a JS, Python or JAR file.'),
  };
  String get identifier =>
      sha256.convert(utf8.encode('${file.absolute.path}\n$entry')).toString();
  LocalProvider(
    this.file,
    this.hosts, {
    this.config,
    this.entry = '',
    this.runtime = '',
    this.deadline = const Duration(seconds: 12),
  });

  Future<String> _digest() async {
    if (!file.isAbsolute ||
        !await file.exists() ||
        await file.length() > 128000000) {
      throw const FormatException('Select a local file up to 128 MB.');
    }
    if (kind == 'Java' && !RegExp(r'^[\w$.]+$').hasMatch(entry)) {
      throw const FormatException(
        'Specify the fully qualified JAR class name with --class.',
      );
    }
    if (config != null &&
        (!await config!.exists() || await config!.length() > 1048576)) {
      throw const FormatException(
        'Configuration must be a local text file up to 1 MB.',
      );
    }
    final digest = await sha256.bind(file.openRead()).first;
    final settings = config == null
        ? ''
        : (await sha256.bind(config!.openRead()).first).toString();
    return sha256.convert(utf8.encode('$digest/$settings')).toString();
  }

  Future<void> approve() async {
    final digest = await _digest();
    stop();
    _approved = digest;
  }

  void stop() {
    for (final process in _children.toList()) {
      process.kill(ProcessSignal.sigkill);
    }
  }

  Future<void> check() async {
    if (_approved.isEmpty || await _digest() != _approved) {
      throw const BridgeError('changed');
    }
  }

  Future<Json> call(String method, Json params, {Future<void>? cancel}) async {
    if (!operations.contains(method)) throw const BridgeError('unsupported');
    await check();
    final environment = Platform.environment;
    final configText = config == null ? '' : await config!.readAsString();
    String path(String name) => File('${hosts.path}/$name').absolute.path;
    final args = switch (kind) {
      'Python' => ['python', '-I', '-B', path('host.py'), file.path],
      'Java' => [
        'java',
        '-Dfile.encoding=UTF-8',
        '-cp',
        file.path,
        path('Host.java'),
        entry,
      ],
      _ => ['node', path('host.mjs'), file.path],
    };
    final input = kind == 'Java'
        ? [
            method,
            params['id'] ?? '',
            params['keyword'] ?? '',
            params['flag'] ?? '',
            params['page'] ?? '1',
            configText,
            jsonEncode(params),
            '',
          ].map((s) => base64Encode(utf8.encode(s.toString()))).join('\n')
        : jsonEncode({
            'method': method,
            'params': params,
            'config': configText,
          });
    final child = await Process.start(
      runtime.isEmpty ? args.first : runtime,
      args.skip(1).toList(),
      runInShell: false,
      includeParentEnvironment: false,
      environment: {
        for (final key in [
          'SystemRoot',
          'WINDIR',
          'PATH',
          'TEMP',
          'TMP',
          'LANG',
          'HOME',
          'JAVA_HOME',
        ])
          if (environment[key] != null) key: environment[key]!,
      },
    );
    _children.add(child);
    final buffer = BytesBuilder(copy: false);
    final done = Completer<void>();
    String? stopped;
    void kill(String code) {
      if (done.isCompleted) return;
      stopped ??= code;
      child.kill(ProcessSignal.sigkill);
    }

    final timer = Timer(deadline, () => kill('timeout'));
    unawaited(
      cancel?.then((_) => kill('cancelled'), onError: (_) => kill('cancelled')),
    );
    final output = child.stdout.listen(
      (chunk) {
        if (buffer.length + chunk.length > 7500000) {
          kill('limit');
          return;
        }
        buffer.add(chunk);
      },
      onError: (_) => kill('failed'),
      onDone: () {
        if (!done.isCompleted) done.complete();
      },
    );
    final errors = child.stderr.listen((_) {}, onError: (_) {});
    try {
      child.stdin.add(utf8.encode(input));
      await child.stdin.close();
      final exit = await child.exitCode.timeout(
        deadline + const Duration(seconds: 1),
      );
      if (stopped != null) throw BridgeError(stopped!);
      if (exit != 0) throw const BridgeError('failed');
      await done.future.timeout(const Duration(seconds: 2));
      if (stopped != null) throw BridgeError(stopped!);
      final result = jsonDecode(utf8.decode(buffer.takeBytes()));
      if (result is! Json) throw const BridgeError('invalid');
      return result;
    } on TimeoutException {
      throw const BridgeError('timeout');
    } finally {
      timer.cancel();
      child.kill(ProcessSignal.sigkill);
      _children.remove(child);
      await output.cancel();
      await errors.cancel();
    }
  }
}
