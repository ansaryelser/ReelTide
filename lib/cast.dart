part of 'core.dart';

bool _privateAddress(InternetAddress address) {
  final octets = address.rawAddress;
  if (address.isLoopback) return true;
  if (octets.length != 4) return false;
  return octets[0] == 10 ||
      octets[0] == 192 && octets[1] == 168 ||
      octets[0] == 172 && octets[1] >= 16 && octets[1] <= 31;
}

Uri rendererUri(String raw, {String? expectedHost}) {
  final uri = Uri.tryParse(raw.trim());
  final ip = uri == null ? null : InternetAddress.tryParse(uri.host);
  if (uri == null ||
      ip == null ||
      !_privateAddress(ip) ||
      !web(raw.trim()) ||
      uri.userInfo.isNotEmpty ||
      uri.hasFragment ||
      uri.host != ip.address ||
      expectedHost != null && uri.host != expectedHost) {
    throw const FormatException('请使用同一台局域网设备的 IP 地址');
  }
  return uri;
}

Uri? rendererLocation(String packet, InternetAddress peer) {
  if (!_privateAddress(peer) || peer.isLoopback || packet.length > 8192) {
    return null;
  }
  final rows = const LineSplitter().convert(packet);
  if (rows.isEmpty || !RegExp(r'^HTTP/1\.[01] 200\b').hasMatch(rows.first)) {
    return null;
  }
  for (final row in rows.skip(1)) {
    if (!row.toLowerCase().startsWith('location:')) continue;
    try {
      return rendererUri(row.substring(9), expectedHost: peer.address);
    } on FormatException {
      return null;
    }
  }
  return null;
}

String _xmlValue(XmlNode node, String name) => str(
  node.descendants
      .whereType<XmlElement>()
      .where((e) => e.name.local == name)
      .firstOrNull
      ?.innerText,
);

XmlDocument _safeXml(String raw) {
  if (raw.toUpperCase().contains('<!DOCTYPE') ||
      raw.toUpperCase().contains('<!ENTITY')) {
    throw const FormatException('不支持此设备描述');
  }
  return XmlDocument.parse(raw);
}

Future<String> _deviceHttp(
  Uri uri,
  RequestScope scope, {
  String? action,
  String? body,
}) async {
  final http = scope.client()..findProxy = (_) => 'DIRECT';
  Future<String> send() async {
    final req = await http.openUrl(body == null ? 'GET' : 'POST', uri);
    req.followRedirects = false;
    if (body != null) {
      req.headers.set('Content-Type', 'text/xml; charset="utf-8"');
      req.headers.set('SOAPACTION', '"$action"');
      req.add(utf8.encode(body));
    }
    final res = await req.close();
    if (res.statusCode != 200) throw HttpException('HTTP ${res.statusCode}');
    final b = BytesBuilder(copy: false);
    await for (final chunk in res) {
      scope.check();
      b.add(chunk);
      if (b.length > 524288) throw const FormatException('设备响应过大');
    }
    return utf8.decode(b.takeBytes(), allowMalformed: true);
  }

  try {
    return await send().timeout(const Duration(seconds: 5));
  } catch (_) {
    scope.check();
    rethrow;
  } finally {
    scope.release(http);
  }
}

String rendererTime(int seconds) {
  final d = Duration(seconds: seconds.clamp(0, 3599999));
  String two(int n) => n.toString().padLeft(2, '0');
  return '${two(d.inHours)}:${two(d.inMinutes % 60)}:${two(d.inSeconds % 60)}';
}

int? _seconds(String value) {
  final match = RegExp(
    r'^(\d{1,3}):([0-5]\d):([0-5]\d)(?:\.\d+)?$',
  ).firstMatch(value);
  if (match == null) return null;
  return int.parse(match[1]!) * 3600 +
      int.parse(match[2]!) * 60 +
      int.parse(match[3]!);
}

typedef RemotePosition = ({int? elapsed, int? duration, String uri});

class Renderer {
  final String name, service;
  final Uri control;
  const Renderer._(this.name, this.control, this.service);
  factory Renderer.parse(Uri location, String raw) {
    final verified = rendererUri(location.toString());
    final doc = _safeXml(raw);
    final root = _xmlValue(doc, 'URLBase');
    final base = root.isEmpty
        ? verified
        : rendererUri(root, expectedHost: verified.host);
    for (final node in doc.descendants.whereType<XmlElement>().where(
      (e) => e.name.local == 'service',
    )) {
      final id = _xmlValue(node, 'serviceType');
      if (!RegExp(
        r'^urn:schemas-upnp-org:service:AVTransport:\d+$',
      ).hasMatch(id)) {
        continue;
      }
      final path = _xmlValue(node, 'controlURL');
      if (path.isEmpty) continue;
      final address = rendererUri(
        base.resolve(path).toString(),
        expectedHost: verified.host,
      );
      final name = _xmlValue(doc, 'friendlyName');
      return Renderer._(
        name.isEmpty ? address.host : String.fromCharCodes(name.runes.take(90)),
        address,
        id,
      );
    }
    throw const FormatException('此设备未提供 AVTransport 控制服务');
  }

  static Future<Renderer> inspect(String address, RequestScope scope) async {
    final uri = rendererUri(address);
    return Renderer.parse(uri, await _deviceHttp(uri, scope));
  }

  Future<XmlDocument> _command(
    String name,
    RequestScope scope, [
    Map<String, String> params = const {},
  ]) async {
    final elements = {'InstanceID': '0', ...params}.entries
        .map((e) => '<${e.key}>${XmlText(e.value).toXmlString()}</${e.key}>')
        .join();
    final body =
        '<?xml version="1.0" encoding="utf-8"?>'
        '<s:Envelope xmlns:s="http://schemas.xmlsoap.org/soap/envelope/" s:encodingStyle="http://schemas.xmlsoap.org/soap/encoding/">'
        '<s:Body><u:$name xmlns:u="$service">$elements</u:$name></s:Body></s:Envelope>';
    final response = _safeXml(
      await _deviceHttp(control, scope, action: '$service#$name', body: body),
    );
    if (!response.descendants.whereType<XmlElement>().any(
      (e) => e.name.local == '${name}Response',
    )) {
      throw const FormatException('设备没有确认操作');
    }
    return response;
  }

  Future<void> send(String url, RequestScope scope) async {
    final uri = Uri.tryParse(url);
    if (uri == null ||
        !web(url) ||
        uri.userInfo.isNotEmpty ||
        uri.host == 'localhost' ||
        InternetAddress.tryParse(uri.host)?.isLoopback == true) {
      throw const FormatException('设备无法直接播放本机文件或回环地址');
    }
    await _command('SetAVTransportURI', scope, {
      'CurrentURI': url,
      'CurrentURIMetaData': '',
    });
    await play(scope);
  }

  Future<void> play(RequestScope scope) async {
    await _command('Play', scope, {'Speed': '1'});
  }

  Future<void> pause(RequestScope scope) async {
    await _command('Pause', scope);
  }

  Future<void> stop(RequestScope scope) async {
    await _command('Stop', scope);
  }

  Future<void> seek(int seconds, RequestScope scope) async {
    await _command('Seek', scope, {
      'Unit': 'REL_TIME',
      'Target': rendererTime(seconds),
    });
  }

  Future<RemotePosition> position(RequestScope scope) async {
    final doc = await _command('GetPositionInfo', scope);
    return (
      elapsed: _seconds(_xmlValue(doc, 'RelTime')),
      duration: _seconds(_xmlValue(doc, 'TrackDuration')),
      uri: _xmlValue(doc, 'TrackURI'),
    );
  }
}

/// Explicit discovery of media renderers on the local link. Only inspect the
/// address advertised by the responder on its own private IPv4 address.
Future<List<Renderer>> discoverRenderers(RequestScope scope) async {
  scope.check();
  final local = await NetworkInterface.list(type: InternetAddressType.IPv4);
  final results = <String, Renderer>{};
  final locations = <Uri>{};
  final reads = <Future<void>>[];
  final socket = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
  final end = Completer<void>();
  void finish() {
    if (!end.isCompleted) end.complete();
  }

  try {
    scope.listen(finish);
    socket.writeEventsEnabled = false;
    socket.multicastHops = 1;
    socket.listen(
      (event) {
        if (event != RawSocketEvent.read ||
            scope.cancelled ||
            end.isCompleted) {
          return;
        }
        final data = socket.receive();
        if (data == null || locations.length >= 20) return;
        final uri = rendererLocation(
          utf8.decode(data.data, allowMalformed: true),
          data.address,
        );
        if (uri == null || !locations.add(uri)) return;
        reads.add(
          Renderer.inspect(uri.toString(), scope).then(
            (r) {
              results[r.control.toString()] = r;
            },
            onError: (_) {
              /* Ignore unrelated or unavailable devices. */
            },
          ),
        );
      },
      onDone: finish,
      onError: (_) => finish(),
    );
    const host = '239.255.255.250';
    final packet = ascii.encode(
      'M-SEARCH * HTTP/1.1\r\nHOST: $host:1900\r\nMAN: "ssdp:discover"\r\nMX: 2\r\nST: urn:schemas-upnp-org:device:MediaRenderer:1\r\n\r\n',
    );
    for (final network in local) {
      final address = network.addresses
          .where((ip) => _privateAddress(ip) && !ip.isLoopback)
          .firstOrNull;
      if (address == null) continue;
      try {
        socket.setRawOption(
          RawSocketOption(
            RawSocketOption.levelIPv4,
            RawSocketOption.IPv4MulticastInterface,
            address.rawAddress,
          ),
        );
        socket.send(packet, InternetAddress(host), 1900);
      } on SocketException {
        /* Skip interfaces without multicast. */
      }
    }
    await end.future.timeout(const Duration(seconds: 3), onTimeout: finish);
  } finally {
    scope.unlisten(finish);
    socket.close();
  }
  await Future.wait(reads);
  scope.check();
  return results.values.toList();
}
