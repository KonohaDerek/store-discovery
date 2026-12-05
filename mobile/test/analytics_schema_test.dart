import 'package:flutter_test/flutter_test.dart';
import 'package:store_discovery/analytics/analytics.dart';

class RecordingAnalyticsSink implements AnalyticsSink {
  final events = <Map<String, Object>>[];

  @override
  void record(Map<String, Object> event) => events.add(event);
}

/// Mirrors the event table in docs/analytics.md.
const envelope = {'schema_version', 'event', 'session', 'at'};
const allowedFields = {
  'search_submitted': {
    'location_source',
    'has_query',
    'has_category',
    'open_now',
    'radius_bucket',
  },
  'search_completed': {'outcome', 'result_count_bucket'},
  'store_opened': {'source'},
  'navigation_opened': {'outcome'},
  'store_shared': {'outcome'},
};

final allEvents = <AnalyticsEvent>[
  for (final locationSource in LocationSource.values)
    for (final radius in RadiusBucket.values)
      SearchSubmitted(
        locationSource: locationSource,
        hasQuery: true,
        hasCategory: false,
        openNow: true,
        radius: radius,
      ),
  for (final count in [0, 1, 2, 5, 6, 40]) SearchCompleted.results(count),
  const SearchCompleted.error(),
  for (final source in StoreOpenSource.values) StoreOpened(source),
  for (final outcome in NavigationOutcome.values) NavigationOpened(outcome),
  for (final outcome in ShareOutcome.values) StoreShared(outcome),
];

void main() {
  test('every event has exactly the documented keys and no doubles', () {
    final sink = RecordingAnalyticsSink();
    final analytics = Analytics(sink);
    allEvents.forEach(analytics.track);

    expect(
      sink.events.map((event) => event['event']).toSet(),
      allowedFields.keys.toSet(),
    );
    final forbiddenKey = RegExp(
      'lat|lng|latitude|longitude|area|query|store|place|correlation',
    );
    for (final event in sink.events) {
      expect(event.keys.toSet(), {
        ...envelope,
        ...allowedFields[event['event']]!,
      });
      expect(event['schema_version'], 1);
      for (final MapEntry(:key, :value) in event.entries) {
        expect(value, isNot(isA<double>()), reason: key);
        expect(value, anyOf(isA<String>(), isA<bool>(), 1), reason: key);
        // A flag such as has_query may name a forbidden value, never hold it.
        if (key.contains(forbiddenKey)) {
          expect(value, isA<bool>(), reason: key);
        }
      }
    }
  });

  test('documents every share outcome', () {
    expect(ShareOutcome.values.map((outcome) => outcome.value), [
      'shared',
      'failed',
      'unknown',
    ]);
  });

  test('records time to the second in UTC', () {
    final sink = RecordingAnalyticsSink();
    Analytics(sink).track(const StoreOpened(StoreOpenSource.deepLink));

    final at = sink.events.single['at'] as String;
    expect(at, matches(RegExp(r'^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\dZ$')));
    expect(DateTime.parse(at).isUtc, isTrue);
  });

  test('keeps one random session per launch', () {
    final sink = RecordingAnalyticsSink();
    final first = Analytics(sink);
    final second = Analytics(sink);
    first.track(const StoreShared(ShareOutcome.shared));
    first.track(const StoreShared(ShareOutcome.failed));
    second.track(const StoreShared(ShareOutcome.shared));

    final sessions = sink.events.map((event) => event['session']).toList();
    expect(sessions[0], matches(RegExp(r'^[0-9a-f]{32}$')));
    expect(sessions[1], sessions[0]);
    expect(sessions[2], isNot(sessions[0]));
  });

  test('buckets result counts and radii', () {
    String countBucket(int count) =>
        SearchCompleted.results(count).fields['result_count_bucket'] as String;
    expect([0, 1, 2, 5, 6, 60].map(countBucket), [
      '0',
      '1',
      '2_5',
      '2_5',
      '6_plus',
      '6_plus',
    ]);
    expect(const SearchCompleted.error().fields, {
      'outcome': 'error',
      'result_count_bucket': '0',
    });
    expect(SearchCompleted.results(0).fields['outcome'], 'empty');
    expect(SearchCompleted.results(3).fields['outcome'], 'results');

    expect([null, 1, 500, 501, 2000, 2001, 10000, 10001].map(RadiusBucket.of), [
      RadiusBucket.none,
      RadiusBucket.le500,
      RadiusBucket.le500,
      RadiusBucket.le2000,
      RadiusBucket.le2000,
      RadiusBucket.le10000,
      RadiusBucket.le10000,
      RadiusBucket.gt10000,
    ]);
  });
}
