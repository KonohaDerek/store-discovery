import 'dart:async';
import 'dart:convert';
import 'dart:io';

class DiscoveryApiClient {
  const DiscoveryApiClient({required this.baseUri});

  static const requestTimeout = Duration(seconds: 10);

  final Uri baseUri;

  /// Sends [query], the search-box text, as the backend `intent`. A null
  /// [openNow] leaves it to the intent; false overrides an open-now phrase.
  /// [preferredCategories] go as one comma-separated value; none omits it.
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
    final parameters = <String, String>{};
    if (query.isNotEmpty) parameters['intent'] = query;
    if (category != null && category.isNotEmpty) {
      parameters['category'] = category;
    }
    if (area != null && area.isNotEmpty) parameters['area'] = area;
    if (latitude != null && longitude != null) {
      parameters['lat'] = latitude.toString();
      parameters['lng'] = longitude.toString();
    }
    if (radiusMeters != null) {
      parameters['radiusMeters'] = radiusMeters.toString();
    }
    if (openNow != null) parameters['openNow'] = '$openNow';
    if (preferredCategories.isNotEmpty) {
      parameters['preferredCategories'] = preferredCategories.join(',');
    }

    final uri = baseUri.replace(
      path: '${baseUri.path.replaceFirst(RegExp(r'/$'), '')}/stores/discover',
      queryParameters: parameters,
    );
    final json = await _getJson(uri, 'Discovery request failed.');
    return DiscoveryResponse.fromJson(json);
  }

  Future<StoreDetail> getStore(String storeId) async {
    final path =
        '${baseUri.path.replaceFirst(RegExp(r'/$'), '')}/stores/'
        '${Uri.encodeComponent(storeId)}';
    final json = await _getJson(
      baseUri.replace(path: path),
      'Store detail request failed.',
    );
    return StoreDetail.fromJson(json);
  }

  Future<Map<String, dynamic>> _getJson(Uri uri, String fallbackMessage) async {
    final httpClient = HttpClient()..connectionTimeout = requestTimeout;

    try {
      final request = await httpClient.getUrl(uri).timeout(requestTimeout);
      final response = await request.close().timeout(requestTimeout);
      final body = await response
          .transform(utf8.decoder)
          .join()
          .timeout(requestTimeout);
      final json = jsonDecode(body) as Map<String, dynamic>;

      if (response.statusCode != HttpStatus.ok) {
        final error = json['error'] as Map<String, dynamic>?;
        throw DiscoveryApiException(
          _failuresByCode[error?['code']] ?? DiscoveryFailure.unavailable,
          error?['message'] as String? ?? fallbackMessage,
        );
      }

      return json;
    } on DiscoveryApiException {
      rethrow;
    } on TimeoutException {
      throw const DiscoveryApiException(
        DiscoveryFailure.timeout,
        'The discovery service timed out. Try again.',
      );
    } on SocketException {
      throw const DiscoveryApiException(
        DiscoveryFailure.network,
        'No network connection. Check your connection and try again.',
      );
    } on FormatException {
      throw const DiscoveryApiException(
        DiscoveryFailure.invalidResponse,
        'The discovery service returned an invalid response.',
      );
    } on HttpException {
      throw const DiscoveryApiException(
        DiscoveryFailure.unavailable,
        'The discovery service is unavailable. Try again.',
      );
    } finally {
      httpClient.close(force: true);
    }
  }
}

enum DiscoveryFailure {
  timeout,
  network,
  unavailable,
  invalidResponse,
  unsupportedIntent,
}

const _failuresByCode = {
  'UNSUPPORTED_DISCOVERY_INTENT': DiscoveryFailure.unsupportedIntent,
};

class DiscoveryApiException implements Exception {
  const DiscoveryApiException(this.failure, this.message);

  final DiscoveryFailure failure;
  final String message;
}

class DiscoveryResponse {
  const DiscoveryResponse({
    required this.items,
    this.nextCursor,
    this.interpretation,
    this.ranking,
  });

  factory DiscoveryResponse.fromJson(Map<String, dynamic> json) {
    final interpretation = json['interpretation'];
    final ranking = json['ranking'];
    return DiscoveryResponse(
      items: (json['items'] as List<dynamic>)
          .map((item) => StoreSummary.fromJson(item as Map<String, dynamic>))
          .toList(),
      nextCursor: json['nextCursor'] as String?,
      interpretation: interpretation is Map<String, dynamic>
          ? DiscoveryInterpretation.fromJson(interpretation)
          : null,
      ranking: ranking is Map<String, dynamic>
          ? RankingStrategy.values.asNameMap()[ranking['strategy']] ??
                RankingStrategy.other
          : null,
    );
  }

  final List<StoreSummary> items;
  final String? nextCursor;
  final DiscoveryInterpretation? interpretation;

  /// How the API ordered [items]; null when the response does not say.
  final RankingStrategy? ranking;
}

/// [other] stands for a strategy this app version does not know yet.
enum RankingStrategy { openStateThenDistance, other }

/// A source-backed fact about why a store is in the results. Each value is
/// copied from the store or from the applied query.
sealed class RankingReason {
  const RankingReason();

  /// Returns null for a signal this app version does not know yet.
  static RankingReason? tryParse(Map<String, dynamic> json) {
    return switch (json) {
      {'signal': 'categoryMatch', 'category': final String category} =>
        CategoryMatchReason(category),
      {'signal': 'keywordInName', 'keyword': final String keyword} =>
        KeywordInNameReason(keyword),
      _ => null,
    };
  }
}

class CategoryMatchReason extends RankingReason {
  const CategoryMatchReason(this.category);

  final String category;
}

class KeywordInNameReason extends RankingReason {
  const KeywordInNameReason(this.keyword);

  final String keyword;
}

class DiscoveryConstraints {
  const DiscoveryConstraints({
    this.category,
    this.openNow,
    this.radiusMeters,
    this.q,
  });

  factory DiscoveryConstraints.fromJson(Map<String, dynamic> json) {
    return DiscoveryConstraints(
      category: json['category'] as String?,
      openNow: json['openNow'] as bool?,
      radiusMeters: json['radiusMeters'] as int?,
      q: json['q'] as String?,
    );
  }

  final String? category;
  final bool? openNow;
  final int? radiusMeters;
  final String? q;
}

/// [other] stands for a reason this app version does not know yet.
enum UnsupportedReason {
  noFactualField,
  timeWindow,
  negated,
  unusableRadius,
  conflicting,
  other,
}

class UnsupportedPhrase {
  const UnsupportedPhrase({required this.phrase, required this.reason});

  factory UnsupportedPhrase.fromJson(Map<String, dynamic> json) {
    return UnsupportedPhrase(
      phrase: json['phrase'] as String,
      reason:
          UnsupportedReason.values.asNameMap()[json['reason']] ??
          UnsupportedReason.other,
    );
  }

  final String phrase;
  final UnsupportedReason reason;
}

enum IntentFallback { none, keyword }

class DiscoveryInterpretation {
  const DiscoveryInterpretation({
    required this.parser,
    required this.applied,
    this.unsupported = const [],
    this.fallback = IntentFallback.none,
  });

  factory DiscoveryInterpretation.fromJson(Map<String, dynamic> json) {
    return DiscoveryInterpretation(
      parser: json['parser'] as String,
      applied: DiscoveryConstraints.fromJson(
        json['applied'] as Map<String, dynamic>,
      ),
      unsupported: (json['unsupported'] as List<dynamic>? ?? const [])
          .map(
            (item) => UnsupportedPhrase.fromJson(item as Map<String, dynamic>),
          )
          .toList(),
      fallback:
          IntentFallback.values.asNameMap()[json['fallback']] ??
          IntentFallback.none,
    );
  }

  final String parser;
  final DiscoveryConstraints applied;
  final List<UnsupportedPhrase> unsupported;
  final IntentFallback fallback;
}

class StoreCoordinates {
  const StoreCoordinates({required this.latitude, required this.longitude});

  final double latitude;
  final double longitude;
}

class StoreSummary {
  const StoreSummary({
    required this.storeId,
    required this.name,
    required this.categories,
    required this.distanceMeters,
    required this.addressSummary,
    required this.openState,
    this.location,
    this.reasons = const [],
  });

  factory StoreSummary.fromJson(Map<String, dynamic> json) {
    return StoreSummary(
      storeId: json['storeId'] as String,
      name: json['name'] as String,
      categories: (json['categories'] as List<dynamic>).cast<String>(),
      distanceMeters: json['distanceMeters'] as int?,
      addressSummary: json['addressSummary'] as String,
      openState: json['openState'] as String,
      location: _coordinatesFromJson(json['location']),
      reasons: (json['reasons'] as List<dynamic>? ?? const [])
          .whereType<Map<String, dynamic>>()
          .map(RankingReason.tryParse)
          .whereType<RankingReason>()
          .toList(),
    );
  }

  final String storeId;
  final String name;
  final List<String> categories;
  final int? distanceMeters;
  final String addressSummary;
  final String openState;
  final StoreCoordinates? location;
  final List<RankingReason> reasons;
}

class StoreDetail {
  const StoreDetail({
    required this.name,
    required this.address,
    required this.businessHours,
    required this.openState,
    this.location,
    this.phone,
    this.website,
    this.navigationTarget,
    this.attribution,
  });

  factory StoreDetail.fromJson(Map<String, dynamic> json) {
    return StoreDetail(
      name: json['name'] as String,
      address: json['fullAddress'] as String?,
      businessHours: (json['businessHours'] as List<dynamic>? ?? const [])
          .cast<String>(),
      openState: json['openState'] as String? ?? 'unknown',
      location: _coordinatesFromJson(json['location']),
      phone: json['phone'] as String?,
      website: json['website'] as String?,
      navigationTarget: json['navigationTarget'] as String?,
      attribution: json['attribution'] as String?,
    );
  }

  final String name;
  final String? address;
  final List<String> businessHours;
  final String openState;
  final StoreCoordinates? location;
  final String? phone;
  final String? website;
  final String? navigationTarget;
  final String? attribution;
}

StoreCoordinates? _coordinatesFromJson(Object? value) {
  if (value is! Map<String, dynamic>) return null;
  final latitude = value['lat'];
  final longitude = value['lng'];
  if (latitude is! num || longitude is! num) return null;
  final coordinates = StoreCoordinates(
    latitude: latitude.toDouble(),
    longitude: longitude.toDouble(),
  );
  if (!coordinates.latitude.isFinite ||
      !coordinates.longitude.isFinite ||
      coordinates.latitude < -90 ||
      coordinates.latitude > 90 ||
      coordinates.longitude < -180 ||
      coordinates.longitude > 180) {
    return null;
  }
  return coordinates;
}
