import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:store_discovery/api/discovery_api_client.dart';

void main() {
  test('parses a discovery response without provider-specific fields', () {
    final response = DiscoveryResponse.fromJson({
      'items': [
        {
          'storeId': 'sample-cafe-1',
          'name': 'North Gate Coffee',
          'categories': ['food.cafe'],
          'distanceMeters': 350,
          'openState': 'open',
          'addressSummary': 'Taipei',
          'location': {'lat': 25.0478, 'lng': 121.5170},
          'source': 'sample',
        },
      ],
      'nextCursor': null,
    });

    expect(response.items.single.name, 'North Gate Coffee');
    expect(response.items.single.storeId, 'sample-cafe-1');
    expect(response.items.single.categories, ['food.cafe']);
    expect(response.items.single.distanceMeters, 350);
    expect(response.items.single.openState, 'open');
    expect(response.items.single.location?.latitude, 25.0478);
    expect(response.items.single.location?.longitude, 121.5170);
    expect(response.interpretation, isNull);
    expect(response.items.single.reasons, isEmpty);
    expect(response.ranking, isNull);
  });

  test('parses ranking and reasons, ignoring unknown signals', () {
    final response = DiscoveryResponse.fromJson({
      'items': [
        {
          'storeId': 'sample-cafe-1',
          'name': 'North Gate Coffee',
          'categories': ['food.cafe'],
          'distanceMeters': 0,
          'openState': 'open',
          'addressSummary': 'Taipei',
          'reasons': [
            {'signal': 'categoryMatch', 'category': 'food.cafe'},
            {'signal': 'preferenceMatch', 'preference': 'quiet'},
            null,
            {'signal': 'keywordInName', 'keyword': 'coffee'},
          ],
        },
      ],
      'nextCursor': null,
      'ranking': {'strategy': 'openStateThenDistance'},
    });

    final reasons = response.items.single.reasons;
    expect(reasons, hasLength(2));
    expect(
      reasons[0],
      isA<CategoryMatchReason>().having(
        (reason) => reason.category,
        'category',
        'food.cafe',
      ),
    );
    expect(
      reasons[1],
      isA<KeywordInNameReason>().having(
        (reason) => reason.keyword,
        'keyword',
        'coffee',
      ),
    );
    expect(response.ranking, RankingStrategy.openStateThenDistance);
  });

  test('maps an unknown ranking strategy to other', () {
    final response = DiscoveryResponse.fromJson({
      'items': <Object>[],
      'nextCursor': null,
      'ranking': {'strategy': 'preferenceThenDistance'},
    });

    expect(response.ranking, RankingStrategy.other);
  });

  test('parses the interpretation of a discovery intent', () {
    final response = DiscoveryResponse.fromJson({
      'items': <Object>[],
      'nextCursor': null,
      'interpretation': {
        'parser': 'rules-v1',
        'applied': {
          'category': 'food.cafe',
          'openNow': true,
          'radiusMeters': null,
          'q': null,
        },
        'unsupported': [
          {'phrase': '適合帶小孩', 'reason': 'noFactualField'},
          {'phrase': '咖啡店或餐廳', 'reason': 'conflicting'},
          {'phrase': '明年', 'reason': 'someFutureReason'},
        ],
        'fallback': 'keyword',
      },
    });

    final interpretation = response.interpretation!;
    expect(interpretation.parser, 'rules-v1');
    expect(interpretation.applied.category, 'food.cafe');
    expect(interpretation.applied.openNow, isTrue);
    expect(interpretation.applied.radiusMeters, isNull);
    expect(interpretation.applied.q, isNull);
    expect(interpretation.fallback, IntentFallback.keyword);
    expect(
      interpretation.unsupported.map((item) => (item.phrase, item.reason)),
      [
        ('適合帶小孩', UnsupportedReason.noFactualField),
        ('咖啡店或餐廳', UnsupportedReason.conflicting),
        ('明年', UnsupportedReason.other),
      ],
    );
  });

  group('against a local server', () {
    late HttpServer server;
    late Uri lastRequest;
    late int status;
    late Map<String, Object?> body;
    var requests = 0;

    setUp(() async {
      requests = 0;
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((request) {
        requests++;
        lastRequest = request.uri;
        request.response
          ..statusCode = status
          ..headers.contentType = ContentType.json
          ..write(jsonEncode(body))
          ..close();
      });
    });

    tearDown(() => server.close(force: true));

    DiscoveryApiClient client() => DiscoveryApiClient(
      baseUri: Uri.parse('http://${server.address.host}:${server.port}/api/v1'),
    );

    test('sends the search text as intent, not q', () async {
      status = 200;
      body = {'items': <Object>[], 'nextCursor': null};

      await client().discover(query: '附近的咖啡店', area: 'Taipei');

      expect(lastRequest.path, '/api/v1/stores/discover');
      expect(lastRequest.queryParameters, {
        'intent': '附近的咖啡店',
        'area': 'Taipei',
      });
    });

    test('sends preferred categories as one comma-separated value', () async {
      status = 200;
      body = {'items': <Object>[], 'nextCursor': null};

      await client().discover(
        query: 'coffee',
        area: 'Taipei',
        preferredCategories: ['food.cafe', 'food.bakery'],
      );

      expect(lastRequest.queryParametersAll['preferredCategories'], [
        'food.cafe,food.bakery',
      ]);
    });

    test('omits preferred categories when there are none', () async {
      status = 200;
      body = {'items': <Object>[], 'nextCursor': null};

      await client().discover(
        query: 'coffee',
        area: 'Taipei',
        preferredCategories: const [],
      );

      expect(lastRequest.queryParameters, {
        'intent': 'coffee',
        'area': 'Taipei',
      });
    });

    test(
      'fails once on invalid preferred categories, without a retry',
      () async {
        status = 400;
        body = {
          'error': {
            'code': 'INVALID_PREFERRED_CATEGORIES',
            'message': 'preferredCategories is invalid.',
          },
        };

        await expectLater(
          client().discover(
            query: 'coffee',
            area: 'Taipei',
            preferredCategories: ['food.cafe'],
          ),
          throwsA(
            isA<DiscoveryApiException>().having(
              (error) => error.failure,
              'failure',
              DiscoveryFailure.unavailable,
            ),
          ),
        );
        expect(requests, 1);
        expect(lastRequest.queryParameters['preferredCategories'], 'food.cafe');
      },
    );

    test('maps an unsupported intent by its error code', () async {
      status = 400;
      body = {
        'error': {
          'code': 'UNSUPPORTED_DISCOVERY_INTENT',
          'message': 'Add a store type or keyword.',
        },
      };

      await expectLater(
        client().discover(query: '適合帶小孩的', area: 'Taipei'),
        throwsA(
          isA<DiscoveryApiException>().having(
            (error) => error.failure,
            'failure',
            DiscoveryFailure.unsupportedIntent,
          ),
        ),
      );
    });
  });

  test('parses store detail fields', () {
    final detail = StoreDetail.fromJson({
      'storeId': 'sample-cafe-1',
      'name': 'North Gate Coffee',
      'categories': ['food.cafe'],
      'distanceMeters': 350,
      'openState': 'open',
      'addressSummary': 'Taipei',
      'location': {'lat': 25.0478, 'lng': 121.5170},
      'source': 'sample',
      'fullAddress': '100 Zhongxiao West Road, Taipei',
      'businessHours': ['09:00–18:00'],
      'phone': null,
      'website': null,
      'navigationTarget': 'https://maps.google.com/',
      'attribution': 'Sample provider data',
    });

    expect(detail.name, 'North Gate Coffee');
    expect(detail.businessHours, ['09:00–18:00']);
    expect(detail.openState, 'open');
    expect(detail.location?.latitude, 25.0478);
    expect(detail.location?.longitude, 121.5170);
    expect(detail.navigationTarget, 'https://maps.google.com/');
    expect(detail.attribution, 'Sample provider data');
  });

  test('keeps missing store detail fields explicit for the UI', () {
    final detail = StoreDetail.fromJson({'name': 'Unknown Store'});

    expect(detail.address, isNull);
    expect(detail.businessHours, isEmpty);
    expect(detail.openState, 'unknown');
    expect(detail.phone, isNull);
    expect(detail.website, isNull);
    expect(detail.navigationTarget, isNull);
    expect(detail.attribution, isNull);
    expect(detail.location, isNull);
  });

  test('ignores invalid store coordinates', () {
    final detail = StoreDetail.fromJson({
      'name': 'Invalid Location Store',
      'location': {'lat': 91, 'lng': 181},
    });

    expect(detail.location, isNull);
  });
}
