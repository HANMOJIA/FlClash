import 'dart:async';
import 'dart:isolate';

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/features/features.dart';
import 'package:fl_clash/l10n/l10n.dart';
import 'package:fl_clash/models/connection_rank.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/state.dart';
import 'package:fl_clash/ui/icons/icons.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'connection_poller.dart';
import 'rank_rows.dart';

class ConnectionRankingsView extends ConsumerStatefulWidget {
  const ConnectionRankingsView({super.key, this.group, this.session = false});

  final RankGroup? group;
  final bool session;

  @override
  ConsumerState<ConnectionRankingsView> createState() =>
      _ConnectionRankingsViewState();
}

class _ConnectionRankingsViewState extends ConsumerState<ConnectionRankingsView>
    with
        WidgetsBindingObserver,
        ActivePollingMixin<ConnectionRankingsView>,
        RouteMotionHoldMixin<ConnectionRankingsView>,
        ConnectionCountersMixin<ConnectionRankingsView> {
  late bool _session = widget.session;
  late RankDimension? _dimension = widget.group == null
      ? RankDimension.app
      : null;
  late RankMetric _metric = _session ? RankMetric.bytes : RankMetric.speed;
  bool _ascending = false;
  bool _closing = false;
  String _query = '';
  int _generation = 0;
  Object? _lineage;
  RankReport? _report;
  ScrollController? _scroll;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _scroll ??= sheetScrollController(context);
  }

  @override
  Duration get pollInterval => const Duration(seconds: 1);

  @override
  Future<void> poll(PollGuard isCurrent) async {
    pollConnections(ref);
    await _refresh();
  }

  Future<void> _refresh() async {
    final generation = ++_generation;
    final log = ref.read(requestsProvider);
    final l = context.appLocalizations;
    final by = _dimension;
    final input = RankInput(
      connections: _session ? log.list : log.activeSnapshot().active,
      archive: _session && by != null
          ? log.archivedRanks(by).toList()
          : const [],
      dimension: by,
      group: widget.group,
      metric: _metric,
      ascending: _ascending,
      query: _query,
      unknown: l.unknown,
      other: l.other,
    );
    final report = input.connections.length + input.archive.length > 3000
        ? await Isolate.run(input.resolve)
        : input.resolve();
    if (!mounted || generation != _generation) return;
    updateWhenRouteSettled(() {
      if (!mounted || generation != _generation) return;
      if (!identical(ref.read(requestsProvider).lineage, log.lineage)) return;
      setState(() {
        _report = report;
        _lineage = log.lineage;
      });
    });
  }

  void _change(VoidCallback update) {
    setState(() {
      update();
      _report = null;
    });
    if (_scroll case final scroll? when scroll.hasClients) scroll.jumpTo(0);
    unawaited(_refresh());
  }

  @override
  void dispose() {
    _scroll?.dispose();
    super.dispose();
  }

  String _groupName(AppLocalizations l) {
    final key = widget.group?.key;
    return key == null
        ? l.rankTitle
        : key.isEmpty
        ? l.unknown
        : key;
  }

  Future<void> _disconnect(
    Iterable<TrackerInfo> connections,
    String name,
  ) async {
    if (_closing) return;
    final log = ref.read(requestsProvider);
    if (!identical(log.lineage, _lineage)) return;
    final targets = RankedSelection(log, connections, group: widget.group);
    final count = targets.remaining(log).length;
    if (count == 0) return;
    final l = context.appLocalizations;
    _closing = true;
    try {
      final confirmed = await dialogs.showMessage(
        title: count == 1 ? l.closeConnection : l.rankClose,
        message: TextSpan(text: l.rankCloseTip(count, name)),
        confirmText: l.close,
        destructive: true,
      );
      if (confirmed != true || !mounted) return;
      final ids = targets.remaining(ref.read(requestsProvider));
      if (ids.isEmpty) return;
      final api = ref.read(coreHandlerProvider).api;
      await globalState.safeRun(
        () => api.closeConnections(ids: ids),
        title: 'close connections',
      );
    } finally {
      _closing = false;
      if (mounted) unawaited(_refresh());
    }
  }

  void _open(RankEntry row) {
    if (row.connection case final info?) {
      final l = context.appLocalizations;
      showTrackerInfoDetail(context, info, l.details(l.connection));
      return;
    }
    final dimension = _dimension;
    final key = row.name;
    if (key == null || dimension == null) return;
    showNestedSheet<void>(
      context,
      builder: (_) => ConnectionRankingsView(
        group: (dimension: dimension, key: key),
        session: _session,
      ),
    );
  }

  Iterable<RankMetric> get _metrics => RankMetric.values.where(
    (metric) => switch (metric) {
      RankMetric.active || RankMetric.failed => _dimension != null && _session,
      RankMetric.count => _dimension != null,
      _ => true,
    },
  );

  Widget _picker(String label, List<PopupMenuItem> items) {
    return PopupAnchor(
      placement: PopupPlacement.overAnchorStart,
      targetBuilder: (open) =>
          TonalButton(label: label, glyph: AppGlyphs.picker, onPressed: open),
      popupBuilder: (_) => PopupMenu(items: items),
    );
  }

  Widget _header(AppLocalizations l, RankReport? report) {
    final group = widget.group;
    return Padding(
      padding: EdgeInsets.symmetric(horizontal: context.listInsets.margin),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 6,
        children: [
          SegmentedControl<bool>(
            segments: [(false, l.rankLive), (true, l.rankSession)],
            value: _session,
            onChanged: (value) => _change(() {
              _session = value;
              _metric = value ? RankMetric.bytes : RankMetric.speed;
              _ascending = false;
            }),
          ),
          Row(
            spacing: 6,
            children: [
              if (group == null)
                Expanded(
                  child: _picker(_dimension?.label(l) ?? l.rankAll, [
                    for (final dimension in [...RankDimension.values, null])
                      PopupMenuItem(
                        label: dimension?.label(l) ?? l.rankAll,
                        checked: dimension == _dimension,
                        onPressed: () => _change(() {
                          _dimension = dimension;
                          if (!_metrics.contains(_metric)) {
                            _metric = _session
                                ? RankMetric.bytes
                                : RankMetric.speed;
                          }
                        }),
                      ),
                  ]),
                )
              else
                Expanded(
                  child: TonalButton(
                    label: l.rankClose,
                    glyph: AppGlyphs.block,
                    onPressed: report == null || report.total.active == 0
                        ? null
                        : () => _disconnect(
                            report.rows.map((row) => row.connection!),
                            _groupName(l),
                          ),
                  ),
                ),
              Expanded(
                child: _picker(_metric.label(l), [
                  for (final metric in _metrics)
                    PopupMenuItem(
                      label: metric.label(l),
                      checked: metric == _metric,
                      onPressed: () => _change(() {
                        _metric = metric;
                        _ascending = metric == RankMetric.name;
                      }),
                    ),
                ]),
              ),
              IconButton(
                tooltip: _ascending ? l.rankDescending : l.rankAscending,
                icon: GlyphIcon(
                  _ascending ? AppGlyphs.arrowUp : AppGlyphs.arrowDown,
                ),
                onPressed: () => _change(() => _ascending = !_ascending),
              ),
            ],
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l = context.appLocalizations;
    final report = _report;
    return Scaffold(
      title: _groupName(l),
      searchState: AppBarSearchState(
        onSearch: (value) {
          if (value != _query) _change(() => _query = value);
        },
      ),
      header: _header(l, report),
      body: NullStatusSwitcher(
        isLoading: report == null,
        isEmpty: report != null && report.rows.isEmpty,
        isSearching: _query.trim().isNotEmpty,
        nullStatus: NullStatus(
          label: l.noData,
          description: _session && _dimension == null ? l.rankRecentOnly : null,
          illustration: NullStatusIllustration.connections,
        ),
        child: report == null
            ? const SizedBox.shrink()
            : RankRows(
                controller: _scroll!,
                session: _session,
                dimension: _dimension,
                report: report,
                metric: _metric,
                onOpen: _open,
                onClose: (info) => _disconnect(
                  [info],
                  [
                    RankDimension.app.keyOf(info),
                    trackerEndpointText(
                      info.title,
                      info.metadata.destinationPort,
                    ),
                    '#${info.id}',
                  ].where((s) => s.isNotEmpty).join(' · '),
                ),
              ),
      ),
    );
  }
}
