part of 'core.dart';

/// Computed once for each source list and permission change. Sites and their
/// nested options are replaced on edit; in-place migrations call invalidate().
class _SiteIndex {
  final (Object?, Object?, Object?) revision;
  final List<J> sites;
  final List<J> enabled, cms;
  final Map<String, J> byId, playable;
  final List<J> sections;
  _SiteIndex._(
    this.revision,
    this.sites,
    this.enabled,
    this.cms,
    this.byId,
    this.playable,
    this.sections,
  );

  factory _SiteIndex(Box box, (Object?, Object?, Object?) revision) {
    final entries = box.connectedSites;
    final values = box.data['disabled'];
    final disabled = values is List
        ? values.whereType<String>().toSet()
        : const <String>{};
    final available = <J>[], browse = <J>[], rows = <J>[];
    final all = <String, J>{}, playable = <String, J>{};
    final groups = <String, List<J>>{};
    for (final site in entries) {
      final id = str(site['uid']);
      all[id] = site;
      if (disabled.contains(id) || siteIssue(site) != null) continue;
      available.add(site);
      playable[id] = site;
      final kind = classify(site);
      if (kind == SiteKind.paired &&
              box._grants[id]?.actions.contains('home') != true ||
          kind == SiteKind.html && str(site['rules']?['home']).isEmpty) {
        continue;
      }
      browse.add(site);
      if (site['manual'] == true || kind == SiteKind.paired) {
        // A subscription's home sections cannot opt a service into discovery.
        if (site['home'] == true) {
          rows.add({'title': site['name'], 'site': site});
        }
      } else {
        (groups[str(site['source'])] ??= []).add(site);
      }
    }
    for (final source in box.active) {
      final group = groups[str(source['path'])];
      if (group == null) continue;
      final cfg = source['tvboxDesktop'];
      final sections = maps(
        cfg is Map && cfg['home'] is Map ? cfg['home']['sections'] : null,
      );
      if (sections.isEmpty) {
        for (final s in group) {
          rows.add({'title': "${s['name']} · 最近更新", 'site': s});
        }
        continue;
      }
      final labels = <String, J>{};
      for (final s in group) {
        labels[str(s['key'])] ??= s;
        labels[str(s['name'])] ??= s;
      }
      for (final row in sections) {
        final target = str(row['site']);
        final site = labels[target];
        if (site != null && target.isNotEmpty) rows.add({...row, 'site': site});
      }
    }
    return _SiteIndex._(
      revision,
      List.unmodifiable(entries),
      List.unmodifiable(available),
      List.unmodifiable(browse),
      all,
      playable,
      List.unmodifiable(rows),
    );
  }

  bool contains(J previous, {bool allowDisabled = false}) {
    final current = (allowDisabled ? byId : playable)[previous['uid']];
    return identical(current, previous) ||
        current != null &&
            current.length == previous.length &&
            previous.entries.every(
              (e) => current.containsKey(e.key) && current[e.key] == e.value,
            );
  }
}

typedef _PendingSite = ({J site, bool allowDisabled});

extension _CatalogueFeeds on Box {
  _SiteIndex get _index {
    final revision = (data['sources'], data['mySites'], data['disabled']);
    final old = _siteIndex;
    if (old != null && old.revision == revision) return old;
    return _siteIndex = _SiteIndex(this, revision);
  }

  void _checkSite(J site, {bool allowDisabled = false}) {
    if (site['_paired'] is _PairId) grantFor(site);
    if (site['source'] != null &&
        !_index.contains(site, allowDisabled: allowDisabled)) {
      throw const FormatException('站点已更改、停用或移除，请刷新后重试');
    }
  }

  void _stopRemovedSites() {
    _siteIndex = null;
    if (_pendingSites.isEmpty) return;
    final sites = _index;
    for (final entry in _pendingSites.entries.toList()) {
      final job = entry.value;
      if (!sites.contains(job.site, allowDisabled: job.allowDisabled)) {
        entry.key.cancel();
      }
    }
  }

  Future<FeedResult> _readSite(
    J site,
    FeedRequest request,
    RequestScope? parent,
    bool allowDisabled,
  ) async {
    if (site['source'] == null) return _feed(site, request, parent);
    final child = RequestScope(diagnostic: parent?.diagnostic == true);
    parent?.listen(child.cancel);
    _pendingSites[child] = (site: site, allowDisabled: allowDisabled);
    try {
      final result = await _feed(site, request, child);
      child.check();
      return result;
    } finally {
      _pendingSites.remove(child);
      if (parent?.diagnostic == true) parent?.traces.addAll(child.traces);
      parent?.unlisten(child.cancel);
      child.cancel();
    }
  }
}
