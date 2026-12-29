import 'dart:isolate';

import 'package:fl_clash/models/connection_rank.dart';
import 'package:fl_clash/models/models.dart';
import 'package:flutter_test/flutter_test.dart';

final _now = DateTime.utc(2026, 12);

TrackerInfo _flow(
  int id, {
  String owner = 'Browser',
  String host = 'Example.Org.',
  String ip = '10.0.0.8',
  String node = 'SG',
  int down = 0,
  int up = 0,
  int rate = 0,
  int upRate = 0,
}) => TrackerInfo(
  id: id,
  start: _now.add(Duration(seconds: id)),
  upload: up,
  download: down,
  downloadSpeed: rate,
  uploadSpeed: upRate,
  metadata: Metadata(
    process: owner,
    host: host,
    sourceIP: ip,
    destinationIP: '203.0.113.9',
    destinationPort: '443',
    network: 'tcp',
  ),
  chains: [node, 'Auto'],
  rule: 'MATCH',
  rulePayload: '',
);

RankReport _report(
  ConnectionLog log, {
  RankDimension? by = RankDimension.app,
  RankMetric metric = RankMetric.speed,
  bool session = false,
  bool ascending = false,
  String query = '',
  RankGroup? group,
}) => RankInput(
  archive: by == null || !session ? [] : log.archivedRanks(by).toList(),
  connections: session ? log.list : log.activeSnapshot().active,
  dimension: by,
  group: group,
  metric: metric,
  ascending: ascending,
  query: query,
  other: 'Other',
  unknown: 'Unknown',
).resolve();

void main() {
  test(
    'live rank groups active links by owner, host, source and actual exit',
    () {
      final log = ConnectionLog(3).open([
        _flow(1, down: 300, rate: 21, upRate: 3),
        _flow(2, host: 'example.org', ip: '10.0.0.2', up: 35, rate: 3),
        _flow(3, owner: 'Chat', node: 'DIRECT', rate: 24),
      ]);
      final live = _report(log);
      expect(live.rows.map((r) => r.name), ['Browser', 'Chat']);
      expect(live.rows.first.count, 2);
      expect(live.total.upRate, 3);
      expect(live.total.downRate, 48);
      expect(live.total.upload, 35);
      expect(live.total.download, 300);
      expect(
        _report(log, by: RankDimension.host).rows.single.name,
        'example.org',
      );
      expect(
        _report(log, by: RankDimension.source).rows.first.name,
        '10.0.0.8',
      );
      expect(_report(log, by: RankDimension.node).rows.map((r) => r.name), [
        'SG',
        'DIRECT',
      ]);
    },
  );

  test('missing owners and hosts use only available metadata', () {
    final base = _flow(1, owner: '', host: '');
    expect(RankDimension.app.keyOf(base), '');
    expect(RankDimension.host.keyOf(base), '203.0.113.9');
    expect(
      RankDimension.app.keyOf(base.copyWith(metadata: const Metadata(uid: 43))),
      'UID 43',
    );
    expect(
      RankDimension.app.keyOf(
        base.copyWith(
          metadata: const Metadata(processPath: r'C:\Apps\browser.exe'),
        ),
      ),
      'browser.exe',
    );
    expect(RankDimension.node.keyOf(base.copyWith(chains: [])), '');
  });

  test(
    'session includes final counters exactly once after detail eviction',
    () {
      var log = ConnectionLog(1).open([_flow(1, down: 5, rate: 400)]);
      log = log.updateTraffic({1: (upload: 7, download: 75)}).close([1], _now);
      log = log.open([_flow(2, down: 9), _flow(3, down: 11, rate: 6)]).close([
        2,
      ], _now);
      expect(log[1], isNull);
      expect(_report(log).total.download, 11);
      for (final by in RankDimension.values) {
        final summary = _report(log, session: true, by: by);
        expect(summary.total.count, 3);
        expect(summary.total.active, 1);
        expect(summary.total.download, 95);
        expect(summary.total.upload, 7);
        expect(summary.total.downRate, 6);
        expect(_report(log, session: true, by: by).total.download, 95);
      }
      expect(_report(ConnectionLog(1), session: true).total.count, 0);
      log = log.closeAll(_now);
      expect(_report(log).rows, isEmpty);
      expect(_report(log, session: true).total.downRate, 0);
    },
  );

  test('overflow keeps the full sum in a separate non-actionable row', () {
    final archive = RankArchive(limit: 1)
      ..record(_flow(1, owner: '', down: 10))
      ..record(_flow(2, owner: 'B', down: 20))
      ..record(_flow(3, owner: 'C', down: 30));
    final rows = archive.rows(RankDimension.app);
    expect(rows.map((r) => r.name), ['', null]);
    expect(rows.last.download, 50);
  });

  test(
    'sorting, reverse order, detail search and group limits are independent',
    () {
      final log = ConnectionLog(2).open([
        _flow(1, owner: 'Alpha', down: 3, up: 40, upRate: 2),
        _flow(2, owner: 'Beta', down: 40, rate: 23),
        _flow(3, owner: 'Beta', host: 'other.net', node: 'UK'),
      ]);
      for (final metric in RankMetric.values) {
        final desc = _report(log, metric: metric);
        final asc = _report(log, metric: metric, ascending: true);
        if (metric == RankMetric.name) {
          expect(asc.rows.first.name, 'Alpha');
          expect(desc.rows.first.name, 'Beta');
        } else {
          expect(
            metric.valueOf(desc.rows.first),
            metric.valueOf(asc.rows.last),
          );
          expect(
            metric.valueOf(desc.rows.last),
            metric.valueOf(asc.rows.first),
          );
        }
      }
      expect(_report(log, query: 'aLpH').total.count, 1);
      expect(
        _report(log, by: null, query: 'bEtA Tcp SG').rows.single.connection?.id,
        2,
      );
      expect(
        _report(
          log,
          by: null,
          query: 'other',
          group: (dimension: RankDimension.node, key: 'SG'),
        ).rows,
        isEmpty,
      );
    },
  );

  test(
    'confirmation excludes new arrivals, other groups, closed and restarted IDs',
    () {
      final first = _flow(1);
      final second = _flow(2);
      final third = _flow(3, owner: 'Other');
      var log = ConnectionLog(3).open([first, second, third]);
      final picked = RankedSelection(
        log,
        log.list,
        group: (dimension: RankDimension.app, key: 'Browser'),
      );
      expect(picked.remaining(log), [1, 2]);
      log = log.close([2], _now).open([_flow(4)]);
      expect(picked.remaining(log), [1]);
      final otherRun = ConnectionLog(3).open([first]);
      expect(picked.remaining(otherRun), isEmpty);
      expect(
        RankedSelection(log, [first.copyWith(start: _now)]).remaining(log),
        isEmpty,
      );
    },
  );

  test('a large snapshot can rank off the UI isolate', () async {
    final input = RankInput(
      connections: List.generate(
        20000,
        (i) => _flow(i, owner: 'App ${i % 40}', rate: i),
      ),
      archive: const [],
      dimension: RankDimension.app,
      metric: RankMetric.speed,
      ascending: false,
      query: '',
      unknown: 'Unknown',
      other: 'Other',
    );
    final report = await Isolate.run(input.resolve);
    expect(report.rows.length, 40);
    expect(report.rows.first.name, 'App 39');
    expect(report.total.active, 20000);
    expect(report.total.downRate, 199990000);
  });
}
