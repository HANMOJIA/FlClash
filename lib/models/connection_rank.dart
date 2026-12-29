import 'package:fl_clash/common/search.dart';

import 'common.dart';

enum RankDimension {
  app,
  host,
  source,
  node;

  String keyOf(TrackerInfo info) {
    final meta = info.metadata;
    switch (this) {
      case app:
        final name = meta.process.trim();
        if (name.isNotEmpty) return name;
        final path = meta.processPath.trim();
        if (path.isNotEmpty) return path.replaceAll('\\', '/').split('/').last;
        return meta.uid > 0 ? 'UID ${meta.uid}' : '';
      case host:
        final host = meta.host.trim().toLowerCase();
        if (host.isEmpty) return meta.destinationIP.trim().toLowerCase();
        return host.endsWith('.') ? host.substring(0, host.length - 1) : host;
      case source:
        return meta.sourceIP.trim().toLowerCase();
      case node:
        return info.chains.firstOrNull?.trim() ?? '';
    }
  }
}

enum RankMetric {
  speed,
  downRate,
  upRate,
  bytes,
  download,
  upload,
  count,
  active,
  failed,
  latest,
  name;

  int valueOf(RankEntry row) => switch (this) {
    speed => row.upRate + row.downRate,
    downRate => row.downRate,
    upRate => row.upRate,
    bytes => row.upload + row.download,
    download => row.download,
    upload => row.upload,
    count => row.count,
    active => row.active,
    failed => row.failed,
    latest => row.latest,
    name => 0,
  };
}

class RankEntry {
  RankEntry(this.name, {this.connection});

  final String? name;
  final TrackerInfo? connection;
  int upload = 0;
  int download = 0;
  int upRate = 0;
  int downRate = 0;
  int count = 0;
  int active = 0;
  int failed = 0;
  int latest = 0;

  void _take(TrackerInfo info) {
    count++;
    upload += info.upload;
    download += info.download;
    if (info.isActive) {
      active++;
      upRate += info.uploadSpeed ?? 0;
      downRate += info.downloadSpeed ?? 0;
    }
    if (info.failure != null) failed++;
    final time = info.start.millisecondsSinceEpoch;
    if (time > latest) latest = time;
  }

  void _merge(RankEntry row) {
    count += row.count;
    active += row.active;
    failed += row.failed;
    upload += row.upload;
    download += row.download;
    upRate += row.upRate;
    downRate += row.downRate;
    if (row.latest > latest) latest = row.latest;
  }
}

/// Only evicted connections enter these counters. Null groups any excess
/// archive keys without limiting current connections or their controls.
class RankArchive {
  RankArchive({this.limit = 16384});

  final int limit;
  final _groups = <RankDimension, Map<String?, RankEntry>>{};

  void record(TrackerInfo info) {
    for (final dimension in RankDimension.values) {
      final rows = _groups[dimension] ??= {};
      final name = dimension.keyOf(info);
      final key = rows.containsKey(name) || rows.length < limit ? name : null;
      (rows[key] ??= RankEntry(key))._take(info);
    }
  }

  Iterable<RankEntry> rows(RankDimension dimension) =>
      _groups[dimension]?.values ?? const [];
}

typedef RankGroup = ({RankDimension dimension, String key});

class RankInput {
  const RankInput({
    required this.connections,
    required this.archive,
    required this.dimension,
    required this.metric,
    required this.ascending,
    required this.query,
    required this.unknown,
    required this.other,
    this.group,
  });

  final List<TrackerInfo> connections;
  final List<RankEntry> archive;
  final RankDimension? dimension;
  final RankGroup? group;
  final RankMetric metric;
  final bool ascending;
  final String query;
  final String unknown;
  final String other;

  String _label(String? key) => switch (key) {
    null => other,
    '' => unknown,
    _ => key,
  };

  bool _matches(SearchQuery search, TrackerInfo info) {
    if (search.isEmpty) return true;
    final meta = info.metadata;
    return search.matches([
      _label(RankDimension.app.keyOf(info)),
      meta.processPath,
      if (meta.uid > 0) '${meta.uid}',
      meta.host,
      meta.sourceIP,
      meta.sourcePort,
      meta.destinationIP,
      meta.destinationPort,
      meta.network,
      meta.remoteDestination,
      info.ruleText,
      ...info.chains,
    ]);
  }

  int _compare(RankEntry a, RankEntry b) {
    final byName = _label(a.name).compareTo(_label(b.name));
    final byMetric = metric == RankMetric.name
        ? byName
        : metric.valueOf(a).compareTo(metric.valueOf(b));
    if (byMetric != 0) return ascending ? byMetric : -byMetric;
    if (byName != 0) return byName;
    return (a.connection?.id ?? 0).compareTo(b.connection?.id ?? 0);
  }

  RankReport resolve() {
    final rows = <RankEntry>[];
    final search = SearchQuery(query);
    final total = RankEntry(null);
    final by = dimension;
    if (by != null) {
      final groups = <String?, RankEntry>{};
      for (final row in archive) {
        groups[row.name] = RankEntry(row.name).._merge(row);
      }
      for (final info in connections) {
        final name = by.keyOf(info);
        (groups[name] ??= RankEntry(name))._take(info);
      }
      for (final row in groups.values) {
        if (search.isNotEmpty && !search.matches([_label(row.name)])) continue;
        total._merge(row);
        rows.add(row);
      }
    } else {
      for (final info in connections) {
        final filter = group;
        if (filter != null && filter.dimension.keyOf(info) != filter.key) {
          continue;
        }
        if (!_matches(search, info)) continue;
        total._take(info);
        rows.add(RankEntry(info.title, connection: info).._take(info));
      }
    }
    rows.sort(_compare);
    return RankReport(rows: rows, total: total);
  }
}

class RankReport {
  const RankReport({required this.rows, required this.total});

  final List<RankEntry> rows;
  final RankEntry total;
}
