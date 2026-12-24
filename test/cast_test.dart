import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:reeltide/core.dart';
import 'package:xml/xml.dart';

void main() {
  const service = 'urn:schemas-upnp-org:service:AVTransport:1';
  String description(String endpoint) =>
      '''<?xml version="1.0"?>
<root xmlns="urn:schemas-upnp-org:device-1-0">
<device><friendlyName>客厅 &amp; 测试</friendlyName>
<serviceList><service><serviceType>$service</serviceType>
<controlURL>$endpoint</controlURL></service></serviceList></device></root>''';

  test('发现报文仅接受同一设备返回的局域网地址，拒绝重定向控制地址和文档声明', () {
    final ip = InternetAddress('192.168.1.3');
    Uri? read(String value) =>
        rendererLocation('HTTP/1.1 200 OK\r\nLOCATION: $value\r\n\r\n', ip);
    final location = read('http://192.168.1.3:80/path/device.xml')!;
    for (final raw in [
      'http://192.168.1.4/path',
      'http://example.invalid/',
      'http://127.0.0.1/',
      'http://a:b@192.168.1.3',
      'file:///private',
    ]) {
      expect(read(raw), isNull);
    }
    final renderer = Renderer.parse(location, description('../control'));
    expect(renderer.control.path, '/control');
    expect(renderer.name, '客厅 & 测试');
    expect(
      () =>
          Renderer.parse(location, description('http://192.168.1.4/different')),
      throwsFormatException,
    );
    expect(
      () => Renderer.parse(location, '<!DOCTYPE root><root/>'),
      throwsFormatException,
    );
    expect(
      () => rendererUri('https://203.0.113.7/test'),
      throwsFormatException,
    );
  });

  test('模拟接收端按序获取地址、播放、跳转、暂停并返回进度，XML 字符不会破坏消息', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final location = 'http://127.0.0.1:${server.port}/device.xml';
    final actions = <String>[];
    const media = 'https://video.invalid/film.mp4?signature=abc&time=456';
    server.listen((req) async {
      final resp = req.response;
      resp.headers.contentType = ContentType.parse('text/xml; charset=utf-8');
      expect(req.headers.value('cookie'), isNull);
      expect(req.headers.value('authorization'), isNull);
      if (req.uri.path == '/device.xml') {
        resp.write(description('/control'));
      } else {
        expect(req.uri.path, '/control');
        final method = req.headers
            .value('soapaction')!
            .split('#')
            .last
            .replaceAll('"', '');
        actions.add(method);
        final doc = XmlDocument.parse(await utf8.decoder.bind(req).join());
        expect(doc.findAllElements('InstanceID').single.innerText, '0');
        if (method == 'SetAVTransportURI') {
          expect(doc.findAllElements('CurrentURI').single.innerText, media);
        } else if (method == 'Seek') {
          expect(doc.findAllElements('Target').single.innerText, '01:02:03');
        }
        final message = method == 'GetPositionInfo'
            ? '<RelTime>01:02:04.044</RelTime><TrackDuration>01:28:00</TrackDuration><TrackURI>${XmlText(media).toXmlString()}</TrackURI>'
            : '';
        resp.write(
          '<s:Envelope xmlns:s="urn:test"><s:Body><u:${method}Response xmlns:u="$service">$message</u:${method}Response></s:Body></s:Envelope>',
        );
      }
      await resp.close();
    });
    final scope = RequestScope();
    final device = await Renderer.inspect(location, scope);
    await expectLater(
      device.send('http://127.0.0.1/test.mp4', scope),
      throwsFormatException,
    );
    await device.send(media, scope);
    await device.seek(3723, scope);
    await device.pause(scope);
    final sample = await device.position(scope);
    expect(sample, (elapsed: 3724, duration: 5280, uri: media));
    await device.play(scope);
    await device.stop(scope);
    expect(actions, [
      'SetAVTransportURI',
      'Play',
      'Seek',
      'Pause',
      'GetPositionInfo',
      'Play',
      'Stop',
    ]);
    scope.cancel();
    await expectLater(device.play(scope), throwsA(isA<RequestCancelled>()));
  });

  test('设备请求不跟随跳转，主动取消能关闭未响应的连接', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final origin = 'http://127.0.0.1:${server.port}';
    int requests = 0;
    final waiting = Completer<void>();
    server.listen((r) async {
      requests++;
      if (r.uri.path == '/hang') {
        waiting.complete();
        return;
      }
      await r.response.redirect(Uri.parse('$origin/other'));
    });
    final scope = RequestScope();
    await expectLater(
      Renderer.inspect('$origin/device', scope),
      throwsA(isA<HttpException>()),
    );
    expect(requests, 1);
    final pending = expectLater(
      Renderer.inspect('$origin/hang', scope),
      throwsA(isA<RequestCancelled>()),
    );
    await waiting.future;
    scope.cancel();
    await pending.timeout(const Duration(seconds: 2));
  });
}
