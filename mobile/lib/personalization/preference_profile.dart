import 'dart:collection';

/// The v1 category IDs in docs/domain.md that can be a preference: every one
/// but `other`.
const preferenceCategories = {
  'food.restaurant',
  'food.cafe',
  'food.bar',
  'food.bakery',
  'retail.convenience',
  'retail.supermarket',
  'retail.shopping',
  'health.pharmacy',
  'health.clinic',
  'service.beauty',
  'service.laundry',
  'service.automotive',
  'leisure.entertainment',
  'leisure.fitness',
  'lodging.hotel',
};

/// The session preference record in docs/personalization.md. It lives in
/// memory only. A favorite's store ID and a recent-search entry are kept only
/// as keys to remove their signal; only [preferredCategories] leaves it.
class PreferenceProfile {
  static const maxPreferred = 5;
  static const favoriteWeight = 2;
  static const searchWeight = 1;

  final _favorites = <String, _Signal>{};
  // By identity: two equal-looking searches are separate entries.
  final _searches = LinkedHashMap<Object, _Signal>.identity();
  // Orders signals by when they were recorded.
  var _clock = 0;

  void addFavorite(String storeId, Iterable<String> categories) {
    _favorites.remove(storeId);
    final counted = categories.where(preferenceCategories.contains).toSet();
    if (counted.isEmpty) return;
    _favorites[storeId] = _Signal(counted, favoriteWeight, ++_clock);
  }

  void removeFavorite(String storeId) => _favorites.remove(storeId);

  /// Counts [appliedCategory] when the search had one, else [typedCategory]
  /// when it is exactly a v1 ID.
  void addSearch(
    Object entry, {
    String? appliedCategory,
    String typedCategory = '',
  }) {
    _searches.remove(entry);
    final category = appliedCategory ?? typedCategory;
    if (!preferenceCategories.contains(category)) return;
    _searches[entry] = _Signal({category}, searchWeight, ++_clock);
  }

  void removeSearch(Object entry) => _searches.remove(entry);

  void clearSearches() => _searches.clear();

  /// At most [maxPreferred] IDs: score descending, then latest signal
  /// descending, then ID ascending.
  List<String> get preferredCategories {
    final scores = <String, int>{};
    final latest = <String, int>{};
    for (final signal in [..._favorites.values, ..._searches.values]) {
      for (final category in signal.categories) {
        scores[category] = (scores[category] ?? 0) + signal.weight;
        if (signal.at > (latest[category] ?? 0)) latest[category] = signal.at;
      }
    }
    final ranked = scores.keys.toList()
      ..sort(
        (a, b) => switch (scores[b]!.compareTo(scores[a]!)) {
          0 => switch (latest[b]!.compareTo(latest[a]!)) {
            0 => a.compareTo(b),
            final order => order,
          },
          final order => order,
        },
      );
    return ranked.take(maxPreferred).toList();
  }
}

class _Signal {
  const _Signal(this.categories, this.weight, this.at);

  final Set<String> categories;
  final int weight;
  final int at;
}
