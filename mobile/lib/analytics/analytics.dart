import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';

/// Product analytics events, documented in docs/analytics.md.
///
/// Every field is an enum or a bool, so a coordinate, a distance or free
/// text such as a query, area or category cannot be recorded.
sealed class AnalyticsEvent {
  const AnalyticsEvent();

  String get name;
  Map<String, Object> get fields;
}

enum LocationSource {
  manualArea('manual_area'),
  deviceLocation('device_location');

  const LocationSource(this.value);
  final String value;
}

enum RadiusBucket {
  none('none'),
  le500('le_500'),
  le2000('le_2000'),
  le10000('le_10000'),
  gt10000('gt_10000');

  const RadiusBucket(this.value);
  final String value;

  static RadiusBucket of(int? meters) => switch (meters) {
    null => none,
    <= 500 => le500,
    <= 2000 => le2000,
    <= 10000 => le10000,
    _ => gt10000,
  };
}

enum SearchOutcome {
  results('results'),
  empty('empty'),
  error('error');

  const SearchOutcome(this.value);
  final String value;
}

enum ResultCountBucket {
  zero('0'),
  one('1'),
  twoToFive('2_5'),
  sixPlus('6_plus');

  const ResultCountBucket(this.value);
  final String value;

  static ResultCountBucket of(int count) => switch (count) {
    <= 0 => zero,
    1 => one,
    <= 5 => twoToFive,
    _ => sixPlus,
  };
}

enum StoreOpenSource {
  searchResults('search_results'),
  favorites('favorites'),
  deepLink('deep_link');

  const StoreOpenSource(this.value);
  final String value;
}

enum NavigationOutcome {
  opened('opened'),
  failed('failed');

  const NavigationOutcome(this.value);
  final String value;
}

enum ShareOutcome {
  shared('shared'),
  failed('failed'),
  unknown('unknown');

  const ShareOutcome(this.value);
  final String value;
}

class SearchSubmitted extends AnalyticsEvent {
  const SearchSubmitted({
    required this.locationSource,
    required this.hasQuery,
    required this.hasCategory,
    required this.openNow,
    required this.radius,
  });

  final LocationSource locationSource;
  final bool hasQuery;
  final bool hasCategory;
  final bool openNow;
  final RadiusBucket radius;

  @override
  String get name => 'search_submitted';

  @override
  Map<String, Object> get fields => {
    'location_source': locationSource.value,
    'has_query': hasQuery,
    'has_category': hasCategory,
    'open_now': openNow,
    'radius_bucket': radius.value,
  };
}

class SearchCompleted extends AnalyticsEvent {
  SearchCompleted.results(int count)
    : outcome = count == 0 ? SearchOutcome.empty : SearchOutcome.results,
      resultCount = ResultCountBucket.of(count);

  const SearchCompleted.error()
    : outcome = SearchOutcome.error,
      resultCount = ResultCountBucket.zero;

  final SearchOutcome outcome;
  final ResultCountBucket resultCount;

  @override
  String get name => 'search_completed';

  @override
  Map<String, Object> get fields => {
    'outcome': outcome.value,
    'result_count_bucket': resultCount.value,
  };
}

class StoreOpened extends AnalyticsEvent {
  const StoreOpened(this.source);

  final StoreOpenSource source;

  @override
  String get name => 'store_opened';

  @override
  Map<String, Object> get fields => {'source': source.value};
}

class NavigationOpened extends AnalyticsEvent {
  const NavigationOpened(this.outcome);

  final NavigationOutcome outcome;

  @override
  String get name => 'navigation_opened';

  @override
  Map<String, Object> get fields => {'outcome': outcome.value};
}

class StoreShared extends AnalyticsEvent {
  const StoreShared(this.outcome);

  final ShareOutcome outcome;

  @override
  String get name => 'store_shared';

  @override
  Map<String, Object> get fields => {'outcome': outcome.value};
}

abstract interface class AnalyticsSink {
  void record(Map<String, Object> event);
}

class NoopAnalyticsSink implements AnalyticsSink {
  const NoopAnalyticsSink();

  @override
  void record(Map<String, Object> event) {}
}

class DebugPrintAnalyticsSink implements AnalyticsSink {
  const DebugPrintAnalyticsSink();

  @override
  void record(Map<String, Object> event) => debugPrint(jsonEncode(event));
}

/// Records events for one app launch. The session id is random, held in
/// memory only and never persisted.
class Analytics {
  Analytics(this.sink) : session = _randomSession();

  /// Release builds record nothing.
  factory Analytics.platformDefault() => Analytics(
    kDebugMode ? const DebugPrintAnalyticsSink() : const NoopAnalyticsSink(),
  );

  static const schemaVersion = 1;

  final AnalyticsSink sink;
  final String session;

  void track(AnalyticsEvent event) {
    // Whole seconds: yyyy-MM-ddTHH:mm:ss plus Z.
    final at = '${DateTime.now().toUtc().toIso8601String().substring(0, 19)}Z';
    try {
      sink.record({
        'schema_version': schemaVersion,
        'event': event.name,
        'session': session,
        'at': at,
        ...event.fields,
      });
    } catch (error) {
      // A failing sink must never break the search, share or navigation flow
      // that recorded the event.
      debugPrint('Analytics sink failed: $error');
    }
  }

  static String _randomSession() {
    final random = Random.secure();
    return List.generate(
      16,
      (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ).join();
  }
}
