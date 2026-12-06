import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:store_discovery/api/discovery_api_client.dart';
import 'package:store_discovery/location/location_service.dart';
import 'package:store_discovery/main.dart';
import 'package:store_discovery/navigation/navigation_service.dart';

class FixtureDiscoveryClient extends DiscoveryApiClient {
  FixtureDiscoveryClient({this.failure, this.interpretation})
    : super(baseUri: Uri.parse('http://fixture'));

  final DiscoveryFailure? failure;
  final DiscoveryInterpretation? interpretation;
  var searchCalls = 0;
  String? lastIntent;
  String? lastCategory;
  String? lastArea;
  int? lastRadius;
  bool? lastOpenNow;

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
    searchCalls++;
    lastIntent = query;
    lastCategory = category;
    lastArea = area;
    lastRadius = radiusMeters;
    lastOpenNow = openNow;
    if (failure case final failure?) {
      throw DiscoveryApiException(failure, 'Fixture failure.');
    }

    return DiscoveryResponse(
      interpretation: interpretation,
      ranking: RankingStrategy.openStateThenDistance,
      items: const [
        StoreSummary(
          storeId: 'sample-cafe-1',
          name: 'North Gate Coffee',
          categories: ['food.cafe'],
          distanceMeters: 350,
          addressSummary: '100 Zhongxiao West Road, Taipei',
          openState: 'open',
          reasons: [CategoryMatchReason('food.cafe')],
        ),
      ],
    );
  }

  @override
  Future<StoreDetail> getStore(String storeId) async {
    return const StoreDetail(
      name: 'North Gate Coffee',
      address: '100 Zhongxiao West Road, Taipei',
      businessHours: ['09:00–18:00'],
      openState: 'open',
      phone: '02-1234-5678',
      website: 'https://example.com',
      navigationTarget: 'https://maps.google.com/',
      attribution: 'Fixture provider data',
    );
  }
}

class FixtureLocationService implements LocationService {
  @override
  Future<LocationPoint> currentLocation() async =>
      const LocationPoint(latitude: 25.0478, longitude: 121.5170);
}

class FixtureNavigationService implements NavigationService {
  String? lastTarget;

  @override
  Future<bool> open(String target) async {
    lastTarget = target;
    return true;
  }
}

Future<void> searchWithManualArea(WidgetTester tester, String query) async {
  await tester.enterText(find.byType(TextField).first, query);
  await tester.enterText(find.byType(TextField).last, 'Taipei');
  await tester.tap(find.text('Search'));
  await tester.pumpAndSettle();
}

Future<void> reveal(WidgetTester tester, Finder finder) async {
  await tester.scrollUntilVisible(
    finder,
    300,
    scrollable: find.byType(Scrollable).first,
  );
}

const kidFriendlyOpenCafe = '附近適合帶小孩、現在還有開的咖啡店';

const kidFriendlyOpenCafeInterpretation = DiscoveryInterpretation(
  parser: 'rules-v1',
  applied: DiscoveryConstraints(category: 'food.cafe', openNow: true),
  unsupported: [
    UnsupportedPhrase(
      phrase: '適合帶小孩',
      reason: UnsupportedReason.noFactualField,
    ),
  ],
);

void main() {
  testWidgets('searches a sentence and lists what it could not check', (
    tester,
  ) async {
    final client = FixtureDiscoveryClient(
      interpretation: kidFriendlyOpenCafeInterpretation,
    );
    await tester.pumpWidget(
      StoreDiscoveryApp(apiClient: client, locale: const Locale('zh', 'TW')),
    );

    await tester.enterText(find.byType(TextField).first, kidFriendlyOpenCafe);
    await tester.enterText(find.byType(TextField).last, '台北');
    await tester.tap(find.text('搜尋'));
    await tester.pumpAndSettle();

    expect(client.lastIntent, kidFriendlyOpenCafe);
    expect(client.lastCategory, isNull);
    expect(client.lastOpenNow, isNull);
    await reveal(tester, find.text('North Gate Coffee'));
    expect(find.text('已套用：咖啡廳 · 目前營業中'), findsOneWidget);
    expect(find.text('無法依「適合帶小孩」篩選，結果未考慮此條件'), findsOneWidget);
    expect(find.text('North Gate Coffee'), findsOneWidget);
    expect(find.text('依營業中優先，再依距離由近到遠排序'), findsOneWidget);
    expect(find.textContaining('符合：咖啡廳'), findsOneWidget);
    expect(find.bySemanticsLabel(RegExp('符合：咖啡廳')), findsOneWidget);
    expect(
      find.bySemanticsLabel(RegExp('North Gate Coffee.*符合：咖啡廳')),
      findsOneWidget,
    );
    final tile = find.ancestor(
      of: find.text('North Gate Coffee'),
      matching: find.byType(Card),
    );
    expect(
      find.descendant(of: tile, matching: find.textContaining('適合帶小孩')),
      findsNothing,
    );
    expect(find.bySemanticsLabel(RegExp('North Gate.*適合帶小孩')), findsNothing);

    await tester.scrollUntilVisible(
      find.widgetWithText(TextField, 'food.cafe'),
      -300,
      scrollable: find.byType(Scrollable).first,
    );
    expect(tester.widget<Switch>(find.byType(Switch)).value, isTrue);
    await tester.ensureVisible(find.text('搜尋'));
    await tester.tap(find.text('搜尋'));
    await tester.pumpAndSettle();

    expect(client.searchCalls, 2);
    expect(client.lastCategory, isNull);
    expect(client.lastOpenNow, isNull);

    await tester.ensureVisible(find.byType(Switch));
    await tester.tap(find.byType(Switch));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('搜尋'));
    await tester.tap(find.text('搜尋'));
    await tester.pumpAndSettle();

    expect(client.searchCalls, 3);
    expect(client.lastOpenNow, isFalse);
  });

  testWidgets('asks for a store type when the sentence has none', (
    tester,
  ) async {
    await tester.pumpWidget(
      StoreDiscoveryApp(
        apiClient: FixtureDiscoveryClient(
          failure: DiscoveryFailure.unsupportedIntent,
        ),
        locale: const Locale('en'),
      ),
    );

    await searchWithManualArea(tester, 'kid friendly');

    expect(
      find.text(
        'These conditions alone cannot be searched. '
        'Add a store type or keyword.',
      ),
      findsOneWidget,
    );
  });

  testWidgets('completes discovery through store detail', (tester) async {
    final navigationService = FixtureNavigationService();
    await tester.pumpWidget(
      StoreDiscoveryApp(
        apiClient: FixtureDiscoveryClient(),
        navigationService: navigationService,
        locale: const Locale('en'),
      ),
    );

    await searchWithManualArea(tester, 'cafe');
    await reveal(tester, find.text('North Gate Coffee'));

    expect(find.text('North Gate Coffee'), findsOneWidget);
    await tester.tap(find.text('North Gate Coffee'));
    await tester.pumpAndSettle();

    expect(find.text('Store details'), findsOneWidget);
    expect(find.text('100 Zhongxiao West Road, Taipei'), findsOneWidget);
    expect(find.text('09:00–18:00'), findsOneWidget);
    expect(find.text('02-1234-5678'), findsOneWidget);
    expect(find.text('https://example.com'), findsOneWidget);
    expect(find.text('https://maps.google.com/'), findsOneWidget);
    expect(find.text('Fixture provider data'), findsOneWidget);
    expect(
      find.text('Map unavailable because this store has no coordinates.'),
      findsOneWidget,
    );

    await tester.tap(find.text('Open navigation'));
    await tester.pump();
    expect(navigationService.lastTarget, 'https://maps.google.com/');
  });

  testWidgets('shows provider failure with a retry action', (tester) async {
    await tester.pumpWidget(
      StoreDiscoveryApp(
        apiClient: FixtureDiscoveryClient(
          failure: DiscoveryFailure.unavailable,
        ),
        locale: const Locale('en'),
      ),
    );

    await searchWithManualArea(tester, 'cafe');

    expect(
      find.text('The discovery service is unavailable. Try again.'),
      findsOneWidget,
    );
    expect(find.text('Retry'), findsOneWidget);
  });

  testWidgets('accepts a category without a keyword', (tester) async {
    final client = FixtureDiscoveryClient();
    await tester.pumpWidget(
      StoreDiscoveryApp(apiClient: client, locale: const Locale('en')),
    );

    await tester.enterText(find.byType(TextField).at(1), 'food.cafe');
    await tester.enterText(find.byType(TextField).last, 'Taipei');
    await tester.tap(find.text('Search'));
    await tester.pumpAndSettle();

    expect(client.lastIntent, isEmpty);
    expect(client.lastCategory, 'food.cafe');
    await reveal(tester, find.text('North Gate Coffee'));
    expect(find.text('North Gate Coffee'), findsOneWidget);
  });

  testWidgets('repeats and clears recent manual searches', (tester) async {
    final client = FixtureDiscoveryClient();
    await tester.pumpWidget(
      StoreDiscoveryApp(apiClient: client, locale: const Locale('en')),
    );

    await searchWithManualArea(tester, 'cafe');
    await reveal(tester, find.text('cafe · Taipei'));

    expect(find.text('Recent searches'), findsOneWidget);
    expect(find.text('cafe · Taipei'), findsOneWidget);

    await tester.tap(find.text('cafe · Taipei'));
    await tester.pumpAndSettle();

    expect(client.searchCalls, 2);
    expect(client.lastIntent, 'cafe');
    expect(client.lastArea, 'Taipei');

    await reveal(tester, find.text('Clear recent searches'));
    await tester.tap(find.text('Clear recent searches'));
    await tester.pump();
    expect(find.text('Recent searches'), findsNothing);
  });

  testWidgets('keeps only the five most recent searches', (tester) async {
    final client = FixtureDiscoveryClient();
    await tester.pumpWidget(
      StoreDiscoveryApp(apiClient: client, locale: const Locale('en')),
    );

    for (var index = 0; index < 6; index++) {
      await searchWithManualArea(tester, 'query-$index');
    }

    await reveal(tester, find.text('query-1 · Taipei'));
    expect(find.text('query-0 · Taipei'), findsNothing);
    expect(find.text('query-1 · Taipei'), findsOneWidget);
    expect(find.text('query-5 · Taipei'), findsOneWidget);
  });

  testWidgets('does not retain precise-location searches', (tester) async {
    await tester.pumpWidget(
      StoreDiscoveryApp(
        apiClient: FixtureDiscoveryClient(),
        locationService: FixtureLocationService(),
        locale: const Locale('en'),
      ),
    );

    await tester.enterText(find.byType(TextField).first, 'cafe');
    await tester.tap(find.text('Use my location'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Search'));
    await tester.pumpAndSettle();

    expect(find.text('Recent searches'), findsNothing);
  });

  testWidgets('adds, lists, and removes a favorite locally', (tester) async {
    await tester.pumpWidget(
      StoreDiscoveryApp(
        apiClient: FixtureDiscoveryClient(),
        locale: const Locale('en'),
      ),
    );

    await searchWithManualArea(tester, 'cafe');
    await reveal(tester, find.byTooltip('Add to favorites'));
    await tester.tap(find.byTooltip('Add to favorites'));
    await tester.pumpAndSettle();

    await reveal(tester, find.text('Favorites'));
    expect(find.text('Favorites'), findsOneWidget);
    final favoriteTile = find.ancestor(
      of: find.byTooltip('Remove from favorites'),
      matching: find.byType(Card),
    );
    expect(
      find.descendant(of: favoriteTile, matching: find.text('Matches: Cafe')),
      findsNothing,
    );
    expect(find.byTooltip('Remove from favorites'), findsOneWidget);

    await tester.tap(find.byTooltip('Remove from favorites'));
    await tester.pumpAndSettle();

    expect(find.text('Favorites'), findsNothing);
    await reveal(tester, find.byTooltip('Add to favorites'));
    expect(find.byTooltip('Add to favorites'), findsOneWidget);
  });

  testWidgets('passes open-now and radius filters to discovery', (
    tester,
  ) async {
    final client = FixtureDiscoveryClient();
    await tester.pumpWidget(
      StoreDiscoveryApp(
        apiClient: client,
        locationService: FixtureLocationService(),
        locale: const Locale('en'),
      ),
    );

    await tester.enterText(find.byType(TextField).first, 'cafe');
    await tester.enterText(find.byType(TextField).at(2), '1000');
    await tester.tap(find.text('Use my location'));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(Switch));
    await tester.tap(find.text('Search'));
    await tester.pumpAndSettle();

    expect(client.lastOpenNow, isTrue);
    expect(client.lastRadius, 1000);
    await reveal(tester, find.text('North Gate Coffee'));
    expect(find.text('North Gate Coffee'), findsOneWidget);
  });

  testWidgets('rejects a radius without device location', (tester) async {
    await tester.pumpWidget(
      StoreDiscoveryApp(
        apiClient: FixtureDiscoveryClient(),
        locale: const Locale('en'),
      ),
    );

    await tester.enterText(find.byType(TextField).first, 'cafe');
    await tester.enterText(find.byType(TextField).at(2), '1000');
    await tester.enterText(find.byType(TextField).last, 'Taipei');
    await tester.tap(find.text('Search'));
    await tester.pumpAndSettle();

    expect(
      find.text('Use your current location before setting a radius.'),
      findsOneWidget,
    );
  });
}
