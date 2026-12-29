import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/features/features.dart';
import 'package:fl_clash/models/connection_rank.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/usage.dart';
import 'package:fl_clash/ui/icons/icons.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

String _rates(RankEntry row) =>
    '↓ ${row.downRate.traffic.show}/s   ↑ ${row.upRate.traffic.show}/s';

String _volume(RankEntry row) =>
    '↓ ${row.download.traffic.show}   ↑ ${row.upload.traffic.show}';

String _value(RankMetric metric, RankEntry row) {
  final value = metric.valueOf(row);
  return switch (metric) {
    RankMetric.speed ||
    RankMetric.downRate ||
    RankMetric.upRate => '${value.traffic.show}/s',
    RankMetric.bytes ||
    RankMetric.download ||
    RankMetric.upload => value.traffic.show,
    RankMetric.latest => DateTime.fromMillisecondsSinceEpoch(value).showTime,
    RankMetric.name => '',
    _ => '$value',
  };
}

class RankRows extends StatelessWidget {
  const RankRows({
    super.key,
    required this.controller,
    required this.session,
    required this.dimension,
    required this.report,
    required this.metric,
    required this.onOpen,
    required this.onClose,
  });

  final ScrollController controller;
  final bool session;
  final RankDimension? dimension;
  final RankReport report;
  final RankMetric metric;
  final ValueChanged<RankEntry> onOpen;
  final ValueChanged<TrackerInfo> onClose;

  @override
  Widget build(BuildContext context) {
    final l = context.appLocalizations;
    final total = report.total;
    final rows = report.rows;
    final largest = switch (metric) {
      RankMetric.name || RankMetric.latest => 0,
      _ =>
        metric.valueOf(rows.first) > metric.valueOf(rows.last)
            ? metric.valueOf(rows.first)
            : metric.valueOf(rows.last),
    };
    return CustomScrollView(
      controller: controller,
      slivers: [
        SliverToBoxAdapter(
          child: Padding(
            padding: EdgeInsets.fromLTRB(
              context.listInsets.margin + 6,
              context.contentTopPadding + 4,
              context.listInsets.margin + 6,
              12,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 4,
              children: [
                Text(
                  _rates(total),
                  style: AppTextStyle.headline.of(context).toTabular,
                ),
                Text(
                  [
                    '${l.connectionsActive} ${total.active}',
                    if (session) '${l.rankCount} ${total.count}',
                    if (total.failed != 0)
                      '${l.connectionsFailed} ${total.failed}',
                    '${l.totalTraffic} ${(total.download + total.upload).traffic.show}',
                  ].join(' · '),
                  style: AppTextStyle.footnote.of(context).toTabular,
                ),
                Text(
                  session
                      ? dimension == null
                            ? l.rankRecentOnly
                            : l.rankHistoryHint
                      : l.rankLiveHint,
                  style: context.listCaptionStyle,
                ),
              ],
            ),
          ),
        ),
        SliverPadding(
          padding: context.listInsets.page(bottom: 20 + context.bottomInset),
          sliver: SliverPrismList(
            itemCount: rows.length,
            itemBuilder: (context, index) {
              final row = rows[index];
              return ItemPositionProvider(
                key: ValueKey((dimension, row.name, row.connection?.id)),
                position: ItemPosition.get(index, rows.length),
                child: _RankRow(
                  rank: index + 1,
                  row: row,
                  app: dimension == RankDimension.app,
                  session: session,
                  metric: metric,
                  largest: largest,
                  onOpen: onOpen,
                  onClose: onClose,
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}

class _RankRow extends ConsumerWidget {
  const _RankRow({
    required this.rank,
    required this.row,
    required this.app,
    required this.session,
    required this.metric,
    required this.largest,
    required this.onOpen,
    required this.onClose,
  });

  final int rank;
  final RankEntry row;
  final bool app;
  final bool session;
  final RankMetric metric;
  final int largest;
  final ValueChanged<RankEntry> onOpen;
  final ValueChanged<TrackerInfo> onClose;

  Widget _heading(BuildContext context, String title, String value) {
    return LayoutBuilder(
      builder: (context, constraints) => Row(
        spacing: 6,
        children: [
          Expanded(
            child: Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: AppTextStyle.subheadline.of(context, emphasized: true),
            ),
          ),
          if (value.isNotEmpty)
            ConstrainedBox(
              constraints: BoxConstraints(
                maxWidth: constraints.maxWidth * 0.48,
              ),
              child: Text(
                value,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AppTextStyle.footnote
                    .of(context, emphasized: true)
                    .toTabular
                    .copyWith(color: context.colorScheme.primary),
              ),
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.appLocalizations;
    final info = row.connection;
    final name = row.name;
    final owner = info != null
        ? RankDimension.app.keyOf(info)
        : app
        ? name
        : null;
    final label = owner != null && owner.isNotEmpty
        ? ref.watch(appLabelProvider(owner)).value
        : null;
    final title = switch (name) {
      null => l.other,
      '' => l.unknown,
      _ when info != null => trackerEndpointText(
        name,
        info.metadata.destinationPort,
      ),
      _ => label ?? name,
    };
    final colors = context.colorScheme;
    final value = _value(metric, row);
    final caption = AppTextStyle.caption1
        .of(context)
        .toTabular
        .copyWith(color: colors.onSurfaceVariant);
    return DecorationListItem(
      minVerticalPadding: 12,
      horizontalTitleGap: 8,
      leading: Text(
        '#$rank',
        style: AppTextStyle.subheadline
            .of(context, emphasized: true)
            .toTabular
            .copyWith(
              color: rank <= 3 ? colors.primary : colors.onSurfaceVariant,
            ),
      ),
      title: _heading(context, title, value),
      subtitle: Padding(
        padding: const EdgeInsets.only(top: 5),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 3,
          children: [
            if (info != null) ...[
              Text(
                [
                  label ?? (owner!.isEmpty ? l.unknown : owner),
                  if (label != null && label != owner) owner!,
                  if (info.metadata.sourceIP.isNotEmpty) info.metadata.sourceIP,
                ].join(' · '),
                style: caption,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
              Text(
                [
                  info.metadata.network.toUpperCase(),
                  info.chains.firstOrNull ?? l.unknown,
                  trackerLifetimeText(info, DateTime.now()),
                  if (!info.isActive)
                    info.failure != null
                        ? l.connectionsFailed
                        : l.connectionClosed,
                ].where((text) => text.isNotEmpty).join(' · '),
                style: caption,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
            ] else ...[
              if (label != null && label != owner)
                Text(
                  owner!,
                  style: caption,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              Text(
                [
                  '${l.connectionsActive} ${row.active}',
                  if (session) '${l.rankCount} ${row.count}',
                  if (row.failed > 0) '${l.connectionsFailed} ${row.failed}',
                ].join(' · '),
                style: caption,
              ),
            ],
            if (row.active > 0) Text(_rates(row), style: caption),
            Text(_volume(row), style: caption),
            if (largest > 0)
              Padding(
                padding: const EdgeInsets.only(top: 3),
                child: LinearProgressIndicator(
                  minHeight: 3,
                  value: (metric.valueOf(row) / largest).clamp(0.0, 1.0),
                ),
              ),
          ],
        ),
      ),
      trailing: info == null
          ? name == null
                ? null
                : const GlyphIcon(AppGlyphs.chevronForward, size: 16)
          : info.isActive
          ? IconButton(
              tooltip: l.closeConnection,
              icon: GlyphIcon(AppGlyphs.block, size: 18, color: colors.error),
              onPressed: () => onClose(info),
            )
          : null,
      onPressed: name == null ? null : () => onOpen(row),
    );
  }
}
