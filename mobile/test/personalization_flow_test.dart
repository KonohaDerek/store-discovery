import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:store_discovery/analytics/analytics.dart';
import 'package:store_discovery/api/discovery_api_client.dart';
import 'package:store_discovery/main.dart';

import 'analytics_schema_test.dart'
    show RecordingAnalyticsSink, allowedFields, envelope;
import 'discovery_smoke_test.dart' show FixtureLocationService, reveal;

const cafe = StoreSummary(
  storeId: 'store-cafe',
  name: 'North Gate Coffee',
  categories: ['food.cafe', 'other'],
  distanceMeters: 350,
  addressSummary: 'Taipei',
  openState: 'open',
);

const bar = StoreSummary(
  storeId: 'store-bar',
  name: 'Corner Pub',
  categories: ['food.bar'],
  distanceMeters: 500,
  addressSummary: 'Taipei',
  openState: 'open',
);

/// Records what each discover call sent. Each query's applied category comes
/// from [appliedCategories]; each completer in [holds] keeps one call pending.
class PreferenceClient extends DiscoveryApiClient {
  PreferenceClient({this.appliedCategories = const {}})
    : super(baseUri: Uri.parse('http://fixture'));

  final Map<String, String> appliedCategories;
  final sent = <List<String>>[];
  final holds = <Completer<void>>[];
  List<StoreSummary> items = const [cafe];
  bool fail = false;
  // Answers like a 400 INVALID_PREFERRED_CATEGORIES when preferences are sent.
  bool rejectPreferences = false;

  @override
  Future<DiscoveryResponse> discover({
    required String query,
    String? category,
    String? area,
    double? latitude,
    double? longitude,
    int? radiusMeters,
    bool? openNow,
    List<String> preferredCategories = const [],
  }) async {
    sent.add(preferredCategories);
    if (holds.isNotEmpty) await holds.removeAt(0).future;
    if (fail || (rejectPreferences && preferredCategories.isNotEmpty)) {
      throw const DiscoveryApiException(
        DiscoveryFailure.unavailable,
        'Fixture failure.',
      );
    }
    final applied = appliedCategories[query];
    return DiscoveryResponse(
      items: items,
      interpretation: query.isEmpty
          ? null
          : DiscoveryInterpretation(
              parser: 'rules-v1',
              applied: DiscoveryConstraints(category: applied),
            ),
    );
  }
}

Future<void> pumpApp(
  WidgetTester tester,
  PreferenceClient client, {
  Analytics? analytics,
}) => tester.pumpWidget(
  StoreDiscoveryApp(
    apiClient: client,
    locationService: FixtureLocationService(),
    analytics: analytics,
    locale: const Locale('en'),
  ),
);

Future<void> searchIn(
  WidgetTester tester,
  String query, {
  String area = 'Taipei',
  String category = '',
}) async {
  // Back to the top, where the lazily built form fields exist.
  await tester.drag(find.byType(Scrollable).first, const Offset(0, 2000));
  await tester.pumpAndSettle();
  await tester.enterText(find.byType(TextField).at(0), query);
  await tester.enterText(find.byType(TextField).at(1), category);
  await tester.enterText(find.byType(TextField).last, area);
  await tester.tap(find.text('Search'));
  await tester.pumpAndSettle();
}

/// Favorites a bar from a search that adds no search signal, so food.bar
/// holds 2 from the oldest signal; later results are the cafe again.
Future<void> favoriteBar(WidgetTester tester, PreferenceClient client) async {
  client.items = const [bar];
  await searchIn(tester, 'nightlife');
  await tapVisible(tester, find.byTooltip('Add to favorites'));
  client.items = const [cafe];
}

Future<void> tapVisible(WidgetTester tester, Finder finder) async {
  await reveal(tester, finder);
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('sends nothing on a fresh start, then a favorite category', (
    tester,
  ) async {
    final client = PreferenceClient();
    await pumpApp(tester, client);

    await searchIn(tester, 'coffee');
    await tapVisible(tester, find.byTooltip('Add to favorites'));
    await searchIn(tester, 'coffee');

    expect(client.sent, [
      isEmpty,
      ['food.cafe'],
    ]);
  });

  testWidgets('unfavoriting removes the favorite category', (tester) async {
    final client = PreferenceClient();
    await pumpApp(tester, client);

    await searchIn(tester, 'coffee');
    await tapVisible(tester, find.byTooltip('Add to favorites'));
    await tapVisible(tester, find.byTooltip('Remove from favorites').first);
    await searchIn(tester, 'coffee');

    expect(client.sent.last, isEmpty);
  });

  testWidgets('a recent search adds its applied or exact typed category', (
    tester,
  ) async {
    final client = PreferenceClient(appliedCategories: {'latte': 'food.cafe'});
    await pumpApp(tester, client);

    await searchIn(tester, 'latte');
    await searchIn(tester, '', category: 'food.bakery');
    await searchIn(tester, '', category: 'bakery');
    await searchIn(tester, 'anything');

    expect(client.sent, [
      isEmpty,
      ['food.cafe'],
      ['food.bakery', 'food.cafe'],
      ['food.bakery', 'food.cafe'],
    ]);
  });

  testWidgets('a successful search with no results still counts', (
    tester,
  ) async {
    final client = PreferenceClient(appliedCategories: {'latte': 'food.cafe'})
      ..items = const [];
    await pumpApp(tester, client);

    await searchIn(tester, 'latte');
    await searchIn(tester, 'anything');

    expect(client.sent.last, ['food.cafe']);
  });

  testWidgets('a failed search adds nothing', (tester) async {
    final client = PreferenceClient(appliedCategories: {'latte': 'food.cafe'})
      ..fail = true;
    await pumpApp(tester, client);

    await searchIn(tester, 'latte');
    client.fail = false;
    await searchIn(tester, 'anything');

    expect(client.sent, [isEmpty, isEmpty]);
  });

  testWidgets('a precise-location search is not recent and adds nothing', (
    tester,
  ) async {
    final client = PreferenceClient(appliedCategories: {'latte': 'food.cafe'});
    await pumpApp(tester, client);

    await tester.enterText(find.byType(TextField).first, 'latte');
    await tester.tap(find.text('Use my location'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Search'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Search'));
    await tester.pumpAndSettle();

    expect(client.sent, [isEmpty, isEmpty]);
  });

  testWidgets('repeating a recent search replaces its signal', (tester) async {
    final client = PreferenceClient(
      appliedCategories: {
        'bread': 'food.bakery',
        'beer': 'food.bar',
        'pub': 'food.bar',
      },
    );
    await pumpApp(tester, client);

    await searchIn(tester, 'bread');
    await searchIn(tester, 'beer');
    await searchIn(tester, 'pub');
    await tapVisible(tester, find.text('bread · Taipei'));
    await tapVisible(tester, find.text('bread · Taipei'));

    // food.bakery stays at 1 however often it repeats; food.bar has 2.
    expect(client.sent.last, ['food.bar', 'food.bakery']);
  });

  testWidgets(
    'a search pushed out of the five recent searches stops counting',
    (tester) async {
      final client = PreferenceClient(
        appliedCategories: {'bread': 'food.bakery'},
      );
      await pumpApp(tester, client);

      await searchIn(tester, 'bread');
      for (var index = 0; index < 5; index++) {
        await searchIn(tester, 'query-$index');
      }
      await searchIn(tester, 'query-5');

      expect(client.sent[5], ['food.bakery']);
      expect(client.sent[6], isEmpty);
    },
  );

  testWidgets('clearing recent searches keeps favorite categories', (
    tester,
  ) async {
    final client = PreferenceClient(
      appliedCategories: {'bread': 'food.bakery'},
    );
    await pumpApp(tester, client);

    await searchIn(tester, 'bread');
    await tapVisible(tester, find.byTooltip('Add to favorites'));
    await tapVisible(tester, find.text('Clear recent searches'));
    await searchIn(tester, 'anything');

    expect(client.sent.last, ['food.cafe']);
  });

  testWidgets('a search answered after a clear counts as added after it', (
    tester,
  ) async {
    final client = PreferenceClient(
      appliedCategories: {'bread': 'food.bakery', 'latte': 'food.cafe'},
    );
    await pumpApp(tester, client);

    await searchIn(tester, 'bread');
    final hold = Completer<void>();
    client.holds.add(hold);
    await tester.enterText(find.byType(TextField).first, 'latte');
    await tester.tap(find.text('Search'));
    await tester.pump();
    await tapVisible(tester, find.text('Clear recent searches'));
    hold.complete();
    await tester.pumpAndSettle();
    await searchIn(tester, 'anything');

    expect(client.sent.last, ['food.cafe']);
  });

  // The record belongs to the disposed page, so what it would have recorded
  // cannot be observed; this only checks that a late response throws nothing.
  testWidgets('a response after the page is gone does not touch it', (
    tester,
  ) async {
    final client = PreferenceClient(appliedCategories: {'latte': 'food.cafe'});
    await pumpApp(tester, client);

    final hold = Completer<void>();
    client.holds.add(hold);
    await tester.enterText(find.byType(TextField).first, 'latte');
    await tester.enterText(find.byType(TextField).last, 'Taipei');
    await tester.tap(find.text('Search'));
    await tester.pump();
    await tester.pumpWidget(const SizedBox());
    hold.complete();
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'overlapping searches answered out of order keep one signal each',
    (tester) async {
      final client = PreferenceClient(
        appliedCategories: {'bread': 'food.bakery', 'latte': 'food.cafe'},
      );
      await pumpApp(tester, client);
      await favoriteBar(tester, client);
      await searchIn(tester, 'bread');
      await searchIn(tester, 'latte');

      // Recent-search tiles stay tappable while a search is pending.
      final first = Completer<void>();
      final second = Completer<void>();
      client.holds.addAll([first, second]);
      await reveal(tester, find.text('bread · Taipei'));
      await tester.tap(find.text('bread · Taipei'));
      await tester.pump();
      await tester.tap(find.text('latte · Taipei'));
      await tester.pump();
      second.complete();
      await tester.pump();
      first.complete();
      await tester.pumpAndSettle();
      await reveal(tester, find.text('bread · Taipei'));
      expect(find.text('bread · Taipei'), findsOneWidget);
      expect(find.text('latte · Taipei'), findsOneWidget);
      await searchIn(tester, 'anything');

      // The older favorite (2) leads only while each search scores 1.
      expect(client.sent, hasLength(6));
      expect(client.sent.last, ['food.bar', 'food.bakery', 'food.cafe']);
    },
  );

  testWidgets(
    'a recent search tapped twice and answered out of order counts once',
    (tester) async {
      final client = PreferenceClient(
        appliedCategories: {'bread': 'food.bakery'},
      );
      await pumpApp(tester, client);
      await favoriteBar(tester, client);
      await searchIn(tester, 'bread');

      final first = Completer<void>();
      final second = Completer<void>();
      client.holds.addAll([first, second]);
      await reveal(tester, find.text('bread · Taipei'));
      await tester.tap(find.text('bread · Taipei'));
      await tester.pump();
      await tester.tap(find.text('bread · Taipei'));
      await tester.pump();
      second.complete();
      await tester.pump();
      first.complete();
      await tester.pumpAndSettle();
      await reveal(tester, find.text('bread · Taipei'));
      expect(find.text('bread · Taipei'), findsOneWidget);
      await searchIn(tester, 'anything');

      expect(client.sent, hasLength(5));
      expect(client.sent.last, ['food.bar', 'food.bakery']);
    },
  );

  testWidgets('a fresh app start has no preferences', (tester) async {
    final client = PreferenceClient(
      appliedCategories: {'bread': 'food.bakery'},
    );
    await pumpApp(tester, client);
    await searchIn(tester, 'bread');
    await tapVisible(tester, find.byTooltip('Add to favorites'));

    await tester.pumpWidget(const SizedBox());
    await pumpApp(tester, client);
    await searchIn(tester, 'anything');

    expect(client.sent.last, isEmpty);
  });

  testWidgets('analytics never carries preferences (#113 adds a boolean)', (
    tester,
  ) async {
    final sink = RecordingAnalyticsSink();
    final client = PreferenceClient(appliedCategories: {'latte': 'food.cafe'});
    await pumpApp(tester, client, analytics: Analytics(sink));

    await searchIn(tester, 'latte');
    await tapVisible(tester, find.byTooltip('Add to favorites'));
    await searchIn(tester, 'latte');

    expect(client.sent.last, ['food.cafe']);
    expect(sink.events, isNotEmpty);
    for (final event in sink.events) {
      expect(event.keys.toSet(), {
        ...envelope,
        ...allowedFields[event['event']]!,
      });
      for (final value in event.values) {
        expect('$value', isNot(contains('food.')));
        expect('$value', isNot(contains(cafe.storeId)));
      }
    }
  });

  testWidgets('a rejected preference shows the failure without a retry', (
    tester,
  ) async {
    final client = PreferenceClient()..rejectPreferences = true;
    await pumpApp(tester, client);
    await searchIn(tester, 'coffee');
    await tapVisible(tester, find.byTooltip('Add to favorites'));

    await searchIn(tester, 'coffee');

    expect(client.sent, [
      isEmpty,
      ['food.cafe'],
    ]);
    await reveal(
      tester,
      find.text('The discovery service is unavailable. Try again.'),
    );
    expect(
      find.text('The discovery service is unavailable. Try again.'),
      findsOneWidget,
    );
  });
}
