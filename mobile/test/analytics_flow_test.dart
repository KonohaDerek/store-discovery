import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:store_discovery/analytics/analytics.dart';
import 'package:store_discovery/api/discovery_api_client.dart';
import 'package:store_discovery/location/location_service.dart';
import 'package:store_discovery/main.dart';
import 'package:store_discovery/share/store_share_service.dart';

import 'analytics_schema_test.dart' show RecordingAnalyticsSink;
import 'discovery_smoke_test.dart'
    show FixtureDiscoveryClient, FixtureNavigationService, reveal;
import 'store_link_flow_test.dart' show RecordingShareService;

const resultsQuery = 'latte';
const emptyQuery = 'unicorn bakery';
const failingQuery = 'broken provider';
const manualArea = 'Xinyi District';

/// Answers [emptyQuery] with no stores and fails [failingQuery].
class ScriptedDiscoveryClient extends FixtureDiscoveryClient {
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
    if (query == emptyQuery) return const DiscoveryResponse(items: []);
    if (query == failingQuery) {
      throw const DiscoveryApiException(
        DiscoveryFailure.unavailable,
        'Fixture failure.',
      );
    }
    return super.discover(
      query: query,
      category: category,
      area: area,
      latitude: latitude,
      longitude: longitude,
      radiusMeters: radiusMeters,
      openNow: openNow,
      preferredCategories: preferredCategories,
    );
  }
}

class PreciseLocationService implements LocationService {
  @override
  Future<LocationPoint> currentLocation() async =>
      const LocationPoint(latitude: 25.033964, longitude: 121.564468);
}

Future<void> tapVisible(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

Future<void> enterVisible(
  WidgetTester tester,
  Finder finder,
  String text,
) async {
  await tester.ensureVisible(finder);
  await tester.enterText(finder, text);
  await tester.pump();
}

Map<String, Object> fieldsOf(Map<String, Object> event) => Map.of(event)
  ..removeWhere(
    (key, _) => const {'schema_version', 'session', 'at'}.contains(key),
  );

/// The mobile KPI formulas from docs/analytics.md, computed per session.
Map<String, double> mobileKpis(List<Map<String, Object>> events) {
  Set<Object> sessionsWith(bool Function(Map<String, Object>) test) =>
      events.where(test).map((event) => event['session']!).toSet();
  bool isEvent(Map<String, Object> event, String name, [String? outcome]) =>
      event['event'] == name &&
      (outcome == null || event['outcome'] == outcome);

  final converted = sessionsWith(
    (event) =>
        isEvent(event, 'navigation_opened', 'opened') ||
        isEvent(event, 'store_shared', 'shared'),
  );
  final searched = sessionsWith((event) => isEvent(event, 'search_completed'));
  final withResults = sessionsWith(
    (event) => isEvent(event, 'search_completed', 'results'),
  );
  final openedFromResults = sessionsWith(
    (event) =>
        isEvent(event, 'store_opened') && event['source'] == 'search_results',
  );
  final opened = sessionsWith((event) => isEvent(event, 'store_opened'));
  final completed = events.where((event) => isEvent(event, 'search_completed'));
  final resulted = completed.where((event) => event['outcome'] == 'results');

  return {
    'discovery_success':
        converted.intersection(searched).length / searched.length,
    'search_result_rate': resulted.length / completed.length,
    'result_to_detail':
        openedFromResults.intersection(withResults).length / withResults.length,
    'detail_to_navigation_or_share':
        converted.intersection(opened).length / opened.length,
  };
}

void main() {
  testWidgets('records the discovery funnel without location or text', (
    tester,
  ) async {
    final sink = RecordingAnalyticsSink();
    await tester.pumpWidget(
      StoreDiscoveryApp(
        apiClient: ScriptedDiscoveryClient(),
        locationService: PreciseLocationService(),
        shareService: RecordingShareService(),
        navigationService: FixtureNavigationService(),
        analytics: Analytics(sink),
        locale: const Locale('en'),
      ),
    );

    await enterVisible(tester, find.byType(TextField).first, resultsQuery);
    await tapVisible(tester, find.text('Use my location'));
    await tapVisible(tester, find.text('Search'));
    await reveal(tester, find.text('North Gate Coffee'));
    await tapVisible(tester, find.text('North Gate Coffee'));
    await tapVisible(tester, find.text('Open navigation'));
    await tapVisible(tester, find.byTooltip('Share store'));
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.drag(find.byType(Scrollable).first, const Offset(0, 2000));
    await tester.pumpAndSettle();

    await enterVisible(tester, find.byType(TextField).first, emptyQuery);
    await tapVisible(tester, find.text('Search'));

    await enterVisible(tester, find.byType(TextField).first, failingQuery);
    await enterVisible(tester, find.byType(TextField).at(3), manualArea);
    await tapVisible(tester, find.text('Search'));

    final events = sink.events;
    const searchedWithLocation = {
      'event': 'search_submitted',
      'location_source': 'device_location',
      'has_query': true,
      'has_category': false,
      'open_now': false,
      'radius_bucket': 'none',
    };
    expect(events.map(fieldsOf).toList(), [
      searchedWithLocation,
      {
        'event': 'search_completed',
        'outcome': 'results',
        'result_count_bucket': '1',
      },
      {'event': 'store_opened', 'source': 'search_results'},
      {'event': 'navigation_opened', 'outcome': 'opened'},
      {'event': 'store_shared', 'outcome': 'shared'},
      searchedWithLocation,
      {
        'event': 'search_completed',
        'outcome': 'empty',
        'result_count_bucket': '0',
      },
      {...searchedWithLocation, 'location_source': 'manual_area'},
      {
        'event': 'search_completed',
        'outcome': 'error',
        'result_count_bucket': '0',
      },
    ]);
    expect(events.map((event) => event['session']).toSet(), hasLength(1));
    expect(events.every((event) => event['schema_version'] == 1), isTrue);

    final recorded = jsonEncode(events);
    for (final secret in [
      '25.03',
      '121.56',
      resultsQuery,
      emptyQuery,
      failingQuery,
      manualArea,
      'sample-cafe-1',
    ]) {
      expect(recorded, isNot(contains(secret)));
    }

    expect(mobileKpis(events), {
      'discovery_success': 1.0,
      'search_result_rate': 1 / 3,
      'result_to_detail': 1.0,
      'detail_to_navigation_or_share': 1.0,
    });
  });

  testWidgets('an unconfirmed share is recorded but not counted as shared', (
    tester,
  ) async {
    final sink = RecordingAnalyticsSink();
    await tester.pumpWidget(
      StoreDiscoveryApp(
        apiClient: ScriptedDiscoveryClient(),
        locationService: PreciseLocationService(),
        shareService: RecordingShareService(ShareResult.unknown),
        navigationService: FixtureNavigationService(),
        analytics: Analytics(sink),
        locale: const Locale('en'),
      ),
    );

    await enterVisible(tester, find.byType(TextField).first, resultsQuery);
    await tapVisible(tester, find.text('Use my location'));
    await tapVisible(tester, find.text('Search'));
    await reveal(tester, find.text('North Gate Coffee'));
    await tapVisible(tester, find.text('North Gate Coffee'));
    await tapVisible(tester, find.byTooltip('Share store'));

    expect(fieldsOf(sink.events.last), {
      'event': 'store_shared',
      'outcome': 'unknown',
    });
    expect(mobileKpis(sink.events), {
      'discovery_success': 0.0,
      'search_result_rate': 1.0,
      'result_to_detail': 1.0,
      'detail_to_navigation_or_share': 0.0,
    });
  });
}
