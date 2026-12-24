part of 'core.dart';

String stationKey(String s) =>
    s.toLowerCase().replaceAll(RegExp(r'[\s\-_.]'), '');
String timeOf(DateTime t) =>
    '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';

DateTime? broadcastTime(dynamic value, {String day = ''}) {
  var t = str(value);
  if (t.isEmpty) return null;
  if (RegExp(r'^\d{10}(?:\d{3})?$').hasMatch(t)) {
    return DateTime.fromMillisecondsSinceEpoch(
      int.parse(t) * (t.length == 10 ? 1000 : 1),
    );
  }
  final xml = RegExp(
    r'^(\d{4})(\d{2})(\d{2})(\d{2})(\d{2})(\d{2})?\s*(Z|[+-]\d{4})?$',
  ).firstMatch(t);
  if (xml != null) {
    t = '${xml[1]}-${xml[2]}-${xml[3]}T${xml[4]}:${xml[5]}:${xml[6] ?? '00'}${xml[7] ?? ''}';
  } else if (RegExp(r'^\d{1,2}:\d\d(:\d\d)?$').hasMatch(t)) {
    if (day.isEmpty) return null;
    if (t.indexOf(':') == 1) t = '0$t';
    t = '${day}T$t';
  }
  return DateTime.tryParse(t)?.toLocal();
}

class Programme {
  final String title, info;
  final DateTime start, end;
  const Programme(this.title, this.start, this.end, {this.info = ''});
  bool current(DateTime now) => !now.isBefore(start) && now.isBefore(end);
  String get timeline => '${timeOf(start)} – ${timeOf(end)}';
}

class ProgrammeGuide {
  final _data = <String, List<Programme>>{};
  final _keys = <(String, int)>{};
  bool get empty => _data.isEmpty;
  void add(String name, Programme p) {
    final k = stationKey(name);
    if (k.isEmpty ||
        p.title.isEmpty ||
        !p.end.isAfter(p.start) ||
        !_keys.add((k, p.start.millisecondsSinceEpoch))) {
      return;
    }
    (_data[k] ??= []).add(p);
  }

  void order() {
    for (final list in _data.values) {
      list.sort((a, b) => a.start.compareTo(b.start));
    }
  }

  void merge(ProgrammeGuide other) {
    for (final e in other._data.entries) {
      for (final p in e.value) {
        add(e.key, p);
      }
    }
    order();
  }

  List<Programme> forStation(String name, {String id = ''}) =>
      _data[stationKey(id)] ?? _data[stationKey(name)] ?? const [];
  ({Programme? now, Programme? next}) upcoming(
    String name, {
    String id = '',
    DateTime? time,
  }) {
    final clock = time ?? DateTime.now();
    final list = forStation(name, id: id);
    var lo = 0, hi = list.length;
    while (lo < hi) {
      final mid = (lo + hi) ~/ 2;
      if (list[mid].start.isAfter(clock)) {
        hi = mid;
      } else {
        lo = mid + 1;
      }
    }
    return (
      now: lo > 0 && list[lo - 1].current(clock) ? list[lo - 1] : null,
      next: lo < list.length ? list[lo] : null,
    );
  }
}

ProgrammeGuide parseGuide(String text) {
  final guide = ProgrammeGuide();
  final raw = text.trimLeft();
  if (raw.startsWith('<')) {
    if (raw.contains('<!ENTITY')) throw const FormatException('不支持自定义 XML 实体');
    final doc = XmlDocument.parse(raw);
    final aliases = <String, List<String>>{};
    for (final node in doc.findAllElements('channel')) {
      final id = str(node.getAttribute('id'));
      aliases[id] = node
          .findElements('display-name')
          .map((e) => str(e.innerText))
          .toList();
    }
    for (final node in doc.findAllElements('programme')) {
      final id = str(node.getAttribute('channel'));
      final title = str(node.getElement('title')?.innerText);
      final start = broadcastTime(node.getAttribute('start')),
          end = broadcastTime(node.getAttribute('stop'));
      if (start == null || end == null) continue;
      final p = Programme(
        title,
        start,
        end,
        info: str(node.getElement('desc')?.innerText),
      );
      guide.add(id, p);
      for (final name in aliases[id] ?? const <String>[]) {
        guide.add(name, p);
      }
    }
  } else {
    void read(dynamic input, String channel, String day, int depth) {
      if (depth > 7) return;
      if (input is List) {
        for (final entry in input) {
          read(entry, channel, day, depth + 1);
        }
        return;
      }
      if (input is! J) return;
      final date = str(input['date'] ?? input['day'] ?? day);
      final group =
          input['epg_data'] ??
          input['programmes'] ??
          input['programs'] ??
          input['events'] ??
          input['epg'] ??
          input['channels'] ??
          input['data'] ??
          input['list'];
      final id = str(
        input['channel'] ??
            input['channel_name'] ??
            input['channelName'] ??
            input['channel_id'] ??
            input['channelId'] ??
            (group != null ? input['name'] ?? input['id'] : null) ??
            channel,
      );
      if (group != null) {
        read(group, id, date, depth + 1);
        return;
      }
      final start = broadcastTime(
        input['start'] ??
            input['startTime'] ??
            input['start_time'] ??
            input['begin'],
        day: date,
      );
      var end = broadcastTime(
        input['end'] ?? input['stop'] ?? input['endTime'] ?? input['end_time'],
        day: date,
      );
      if (start != null && end != null) {
        if (end.isBefore(start) && date.isNotEmpty) {
          end = end.add(const Duration(days: 1));
        }
        final title = str(
          input['title'] ??
              input['name'] ??
              input['programme'] ??
              input['programName'],
        );
        guide.add(
          id,
          Programme(
            title,
            start,
            end,
            info: str(input['desc'] ?? input['description']),
          ),
        );
      } else {
        for (final e in input.entries) {
          if (e.value is List || e.value is J) {
            read(e.value, e.key, date, depth + 1);
          }
        }
      }
    }

    read(jsonDecode(raw), '', '', 0);
  }
  if (guide.empty) throw const FormatException('未识别到节目单');
  guide.order();
  return guide;
}

String? replayUrl(
  String template,
  Programme p, {
  DateTime? time,
  int days = 7,
}) {
  final now = time ?? DateTime.now();
  if (template.isEmpty ||
      p.end.isAfter(now) ||
      p.start.isBefore(now.subtract(Duration(days: days)))) {
    return null;
  }
  final start = p.start.millisecondsSinceEpoch ~/ 1000,
      end = p.end.millisecondsSinceEpoch ~/ 1000;
  var url = template;
  for (final e in {
    'utcend': end,
    'utc': start,
    'start': start,
    'end': end,
    'duration': end - start,
    'lutc': now.millisecondsSinceEpoch ~/ 1000,
    'offset': now.millisecondsSinceEpoch ~/ 1000 - start,
  }.entries) {
    url = url
        .replaceAll('\$${e.key}', e.value.toString())
        .replaceAll('{${e.key}}', e.value.toString());
  }
  return web(url) && url != template && !url.contains('{') ? url : null;
}
