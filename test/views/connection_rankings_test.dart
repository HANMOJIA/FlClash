import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/connection_rank.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/app.dart';
import 'package:fl_clash/providers/core.dart';
import 'package:fl_clash/providers/database.dart';
import 'package:fl_clash/state.dart';
import 'package:fl_clash/ui/ui.dart';
import 'package:fl_clash/views/connection/connection_rankings.dart';
import 'package:fl_clash/views/connection/rank_rows.dart';
import 'package:fl_clash/views/connection/requests.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

import '../helpers/core_mocks.dart';
import '../helpers/fed_connection_book.dart';
import '../helpers/test_app.dart';
import '../helpers/test_profiles.dart';

TrackerInfo _flow(int id, String process, {int bytes = 0}) => TrackerInfo(
  id: id,
  start: DateTime.utc(2026, 1, 1, 0, 0, id),
  metadata: Metadata(
    process: process,
    host: 'test$id.example',
    destinationPort: '443',
    sourceIP: '192.0.2.$id',
    network: 'tcp',
  ),
  download: bytes,
  chains: const ['SG', 'Auto'],
  rule: 'MATCH',
  rulePayload: '',
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late ProviderContainer container;
  late CoreMocks mocks;
  late List<TrackerInfo> opened;
  late FedConnectionBook book;

  setUp(() {
    opened = [_flow(1, 'Browser'), _flow(2, 'Mail')];
    mocks = coreMocks();
    book = FedConnectionBook()..feed = () => opened;
    container = ProviderContainer(
      overrides: [
        profilesProvider.overrideWith(TestProfiles.new),
        coreHandlerProvider.overrideWithValue(mocks.controller),
        connectionBookProvider.overrideWithValue(book),
      ],
    );
    globalState.container = container;
    container.read(coreStatusProvider.notifier).value = CoreStatus.connected;
    when(
      () => mocks.api.closeConnections(ids: any(named: 'ids')),
    ).thenAnswer((_) async {});
  });

  tearDown(() => container.dispose());

  Future<void> show(
    WidgetTester tester,
    Widget view, {
    double width = 390,
    Locale locale = const Locale('en'),
  }) async {
    tester.view.physicalSize = Size(width, 850);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: TestApp(locale: locale, child: view),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> finish(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 2));
    expect(book.demand.wanted, isFalse);
    expect(tester.takeException(), isNull);
  }

  RankReport report(WidgetTester tester) =>
      tester.widget<RankRows>(find.byType(RankRows).last).report;

  testWidgets('mobile entry opens live ranks and drills into the right owner', (
    tester,
  ) async {
    await show(tester, const RequestsView(), locale: const Locale('zh'));
    await tester.tap(find.text('实时排行'));
    await tester.pumpAndSettle();
    expect(find.text('#1'), findsOneWidget);
    await tester.tap(find.text('Mail').last);
    await tester.pumpAndSettle();
    expect(find.text('test2.example:443'), findsOneWidget);
    expect(find.text('test1.example:443'), findsNothing);
    expect(find.textContaining('192.0.2.2'), findsOneWidget);
    expect(find.textContaining('SG'), findsWidgets);
    await finish(tester);
  });

  testWidgets(
    'one-second samples reorder live rows and session retains closed traffic',
    (tester) async {
      await show(tester, const ConnectionRankingsView(), width: 1200);
      expect(book.demand.wanted, isTrue);
      expect(report(tester).rows.first.name, 'Browser');
      opened = [_flow(1, 'Browser', bytes: 40), _flow(2, 'Mail', bytes: 6400)];
      final snapshot = book.read();
      container
          .read(requestsProvider.notifier)
          .poll(
            snapshot.trackers,
            snapshot.details,
            DateTime.now().add(const Duration(seconds: 1)),
          );
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();
      expect(report(tester).rows.first.name, 'Mail');
      expect(report(tester).rows.first.downRate, greaterThan(0));
      opened = [opened.first];
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();
      expect(report(tester).rows.single.name, 'Browser');
      await tester.tap(find.text('This run'));
      await tester.pumpAndSettle();
      expect(report(tester).total.download, 6440);
      expect(report(tester).total.active, 1);
      expect(report(tester).rows.first.name, 'Mail');
      await finish(tester);
    },
  );

  const browser = ConnectionRankingsView(
    group: (dimension: RankDimension.app, key: 'Browser'),
  );

  testWidgets('empty ranks populate, change dimension and reverse the sort', (
    tester,
  ) async {
    opened.clear();
    await show(tester, const ConnectionRankingsView());
    expect(find.byType(NullStatus), findsOneWidget);
    opened = [
      _flow(1, 'Browser', bytes: 128),
      _flow(2, 'Browser', bytes: 8192),
    ];
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    expect(report(tester).rows.single.active, 2);
    await tester.tap(find.text('App'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Domain').last);
    await tester.pumpAndSettle();
    expect(report(tester).rows.length, 2);
    await tester.tap(find.text('Network speed'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Download').last);
    await tester.pumpAndSettle();
    expect(report(tester).rows.first.name, 'test2.example');
    await tester.tap(find.byTooltip('Ascending'));
    await tester.pumpAndSettle();
    expect(report(tester).rows.first.name, 'test1.example');
    opened.clear();
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    expect(find.byType(NullStatus), findsOneWidget);
    await finish(tester);
  });

  testWidgets(
    'a new core session invalidates the dialog even when IDs repeat',
    (tester) async {
      await show(tester, browser);
      await tester.tap(find.byTooltip('Close connection'));
      await tester.pumpAndSettle();
      container.read(requestsProvider.notifier)
        ..startOver()
        ..addRequests(opened);
      await tester.tap(find.widgetWithText(TextButton, 'Close'));
      await tester.pumpAndSettle();
      verifyNever(() => mocks.api.closeConnections(ids: any(named: 'ids')));
      await finish(tester);
    },
  );

  testWidgets(
    'a group confirmation excludes the next connection and other apps',
    (tester) async {
      opened.add(_flow(3, 'Browser'));
      await show(tester, browser);
      await tester.tap(find.text('Disconnect matches').first);
      await tester.pumpAndSettle();
      verifyNever(() => mocks.api.closeConnections(ids: any(named: 'ids')));
      opened.add(_flow(4, 'Browser'));
      container.read(requestsProvider.notifier).addRequests([opened.last]);
      await tester.tap(find.widgetWithText(TextButton, 'Close'));
      await tester.pumpAndSettle();
      final closed = verify(
        () => mocks.api.closeConnections(ids: captureAny(named: 'ids')),
      ).captured.single;
      expect(closed, unorderedEquals([1, 3]));
      await finish(tester);
    },
  );

  testWidgets('single disconnect can be cancelled, then closes only that ID', (
    tester,
  ) async {
    await show(tester, browser, width: 340);
    await tester.tap(find.byTooltip('Close connection'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(TextButton, 'Cancel'));
    await tester.pumpAndSettle();
    verifyNever(() => mocks.api.closeConnections(ids: any(named: 'ids')));
    await tester.tap(find.byTooltip('Close connection'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(TextButton, 'Close'));
    await tester.pumpAndSettle();
    verify(() => mocks.api.closeConnections(ids: [1])).called(1);
    await finish(tester);
  });
}
