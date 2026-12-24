import 'dart:io';
import 'runner.dart';

/// Integration test using self-contained fixtures. Needs Node 18+, Python
/// 3.9+ and JDK 17+. No live stream, plugin download or external API.
Future<void> main() async {
  final root = File.fromUri(Platform.script).parent;
  final hosts = Directory('${root.path}/hosts');
  final samples = Directory('${root.path}/samples');
  final work = await Directory.systemTemp.createTemp('reeltide-bridge-test-');
  final suffix = Platform.isWindows ? '.exe' : '';
  final home =
      Platform.environment['JAVA_HOME_17_X64'] ??
      Platform.environment['JAVA_HOME'];
  String jdk(String command) =>
      home == null || home.isEmpty ? command : '$home/bin/$command$suffix';
  Future<void> run(String command, List<String> args) async {
    final p = await Process.run(jdk(command), args, runInShell: false);
    if (p.exitCode != 0) throw StateError('$command · ${p.stderr}');
  }

  try {
    final jar = File('${work.path}/sample.jar');
    await run('javac', ['-d', work.path, '${samples.path}/Sample.java']);
    await run('jar', [
      '--create',
      '--file',
      jar.path,
      '-C',
      work.path,
      'Sample.class',
    ]);
    final cfg = File('${work.path}/config.txt');
    await cfg.writeAsString('https://example.invalid/sample.mp4');
    for (final provider in [
      LocalProvider(File('${samples.path}/media.mjs'), hosts, config: cfg),
      LocalProvider(File('${samples.path}/media.py'), hosts, config: cfg),
      LocalProvider(jar, hosts, entry: 'Sample', runtime: jdk('java')),
    ]) {
      await provider.approve();
      for (final method in operations) {
        final value = await provider.call(method, {
          'keyword': '浮光',
          'page': 2,
          'flag': 'sample',
          'id': method == 'detail' ? 'demo' : 'sample',
        });
        if (method == 'play'
            ? value['url'] != 'https://example.invalid/sample.mp4'
            : (value['list'] as List).single['vod_id'] != 'demo') {
          throw StateError('${provider.kind} · $method');
        }
      }
      stdout.writeln('PASS ${provider.kind} home/category/search/detail/play');
    }
    await cfg.writeAsString('https://example.invalid/sample2.mp4');
    final local = LocalProvider(
      File('${samples.path}/media.mjs'),
      hosts,
      config: cfg,
    );
    await local.approve();
    await cfg.writeAsString('https://example.invalid/new.mp4');
    try {
      await local.call('play', {});
      throw StateError('Edited config accepted without approval');
    } on BridgeError catch (e) {
      if (e.code != 'changed') rethrow;
    }
    await local.approve();
    if ((await local.call('play', {}))['url'] !=
        'https://example.invalid/new.mp4') {
      throw StateError('Reload failed');
    }
    final hanging = File('${work.path}/timeout.mjs');
    await hanging.writeAsString(
      'export function home(){return new Promise(resolve=>setTimeout(resolve,10000))}',
    );
    final slow = LocalProvider(
      hanging,
      hosts,
      deadline: const Duration(milliseconds: 500),
    );
    await slow.approve();
    try {
      await slow.call('home', {});
      throw StateError('Missing timeout');
    } on BridgeError catch (e) {
      if (e.code != 'timeout') rethrow;
    }
    stdout.writeln('PASS edits require approval, reload and process timeout');
  } finally {
    await work.delete(recursive: true);
  }
}
