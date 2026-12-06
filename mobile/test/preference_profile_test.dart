import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:store_discovery/personalization/preference_profile.dart';

/// Stands in for a recent-search entry; the profile keys searches by identity.
class Entry {
  Entry(this.name);

  final String name;
}

void main() {
  test(
    'preference categories are the v1 list in docs/domain.md minus other',
    () {
      final domain = File('../docs/domain.md').readAsStringSync();
      final section = domain
          .split('## Normalized categories — v1')[1]
          .split('\n\n')
          .firstWhere((block) => block.trim().isNotEmpty);
      final documented = section
          .split('\n')
          .map((line) => line.trim())
          .where((line) => line.startsWith('- '))
          .map((line) => line.substring(2))
          .toSet();

      expect(documented, contains('other'));
      expect(preferenceCategories, documented.difference({'other'}));
    },
  );

  group('PreferenceProfile', () {
    late PreferenceProfile profile;

    setUp(() => profile = PreferenceProfile());

    test('is empty when new', () {
      expect(profile.preferredCategories, isEmpty);
    });

    test('a favorite adds 2 to each distinct v1 category once', () {
      profile.addSearch(Entry('a'), typedCategory: 'food.bakery');
      profile.addSearch(Entry('b'), typedCategory: 'food.bakery');
      profile.addSearch(Entry('c'), typedCategory: 'food.bakery');
      profile.addFavorite('store-1', [
        'food.cafe',
        'other',
        'food.cafe',
        'point_of_interest',
        'cafe',
      ]);

      // food.bakery 3 beats food.cafe 2; counting food.cafe twice (4) would not.
      expect(profile.preferredCategories, ['food.bakery', 'food.cafe']);
    });

    test('a favorite without a v1 category adds nothing', () {
      profile.addFavorite('store-1', ['other', 'point_of_interest']);

      expect(profile.preferredCategories, isEmpty);
    });

    test('a search adds 1 for its applied v1 category', () {
      profile.addSearch(
        Entry('a'),
        appliedCategory: 'food.cafe',
        typedCategory: 'food.bar',
      );

      expect(profile.preferredCategories, ['food.cafe']);
    });

    test(
      'a non-v1 applied category adds nothing and ignores the typed one',
      () {
        profile.addSearch(
          Entry('a'),
          appliedCategory: 'other',
          typedCategory: 'food.cafe',
        );
        profile.addSearch(
          Entry('b'),
          appliedCategory: 'point_of_interest',
          typedCategory: 'food.cafe',
        );

        expect(profile.preferredCategories, isEmpty);
      },
    );

    test(
      'without an applied category only an exact v1 typed category counts',
      () {
        profile.addSearch(Entry('a'), typedCategory: 'cafe');
        profile.addSearch(Entry('b'), typedCategory: 'Food.Cafe');
        profile.addSearch(Entry('c'), typedCategory: 'other');
        profile.addSearch(Entry('d'), typedCategory: '');
        expect(profile.preferredCategories, isEmpty);

        profile.addSearch(Entry('e'), typedCategory: 'food.bakery');
        expect(profile.preferredCategories, ['food.bakery']);
      },
    );

    test('ranks by score, then latest signal, then category ID', () {
      profile.addSearch(Entry('a'), typedCategory: 'retail.shopping');
      profile.addSearch(Entry('b'), typedCategory: 'food.bar');
      profile.addFavorite('store-1', ['health.pharmacy', 'food.bakery']);
      profile.addSearch(Entry('c'), typedCategory: 'food.cafe');

      // 2 + 2 (one signal, same time, so ID order), then 1s newest first.
      expect(profile.preferredCategories, [
        'food.bakery',
        'health.pharmacy',
        'food.cafe',
        'food.bar',
        'retail.shopping',
      ]);
    });

    test('keeps only the top 5 categories', () {
      profile.addFavorite('store-1', ['food.cafe']);
      profile.addFavorite('store-2', ['food.bar']);
      profile.addFavorite('store-3', ['food.bakery']);
      profile.addFavorite('store-4', ['health.pharmacy']);
      profile.addFavorite('store-5', ['lodging.hotel']);
      profile.addSearch(Entry('a'), typedCategory: 'retail.shopping');

      expect(profile.preferredCategories, [
        'lodging.hotel',
        'health.pharmacy',
        'food.bakery',
        'food.bar',
        'food.cafe',
      ]);
    });

    test('a category scored by several signals uses its latest one', () {
      profile.addSearch(Entry('a'), typedCategory: 'food.cafe');
      profile.addFavorite('store-1', ['food.bar']);
      profile.addFavorite('store-2', ['food.bakery']);
      profile.addSearch(Entry('b'), typedCategory: 'food.cafe');

      // All score 2; food.cafe's latest signal is the newest.
      expect(profile.preferredCategories, [
        'food.cafe',
        'food.bakery',
        'food.bar',
      ]);
    });

    test('unfavoriting removes the store signal and its recency', () {
      final search = Entry('a');
      profile.addSearch(search, typedCategory: 'food.cafe');
      profile.addSearch(Entry('b'), typedCategory: 'food.bar');
      profile.addFavorite('store-1', ['food.cafe']);
      expect(profile.preferredCategories, ['food.cafe', 'food.bar']);

      profile.removeFavorite('store-1');

      // food.cafe falls back to its older search signal, behind food.bar.
      expect(profile.preferredCategories, ['food.bar', 'food.cafe']);

      profile.removeSearch(search);
      expect(profile.preferredCategories, ['food.bar']);
    });

    test('favoriting again after unfavoriting counts as a new signal', () {
      profile.addFavorite('store-1', ['food.cafe']);
      profile.addFavorite('store-2', ['food.bar']);
      profile.removeFavorite('store-1');
      profile.addFavorite('store-1', ['food.cafe']);

      expect(profile.preferredCategories, ['food.cafe', 'food.bar']);
    });

    test('removing a search signal leaves an equal search alone', () {
      final first = Entry('same');
      final second = Entry('same');
      profile.addSearch(first, typedCategory: 'food.cafe');
      profile.addSearch(second, typedCategory: 'food.cafe');

      profile.removeSearch(first);
      expect(profile.preferredCategories, ['food.cafe']);

      profile.removeSearch(second);
      expect(profile.preferredCategories, isEmpty);
    });

    test('clearing searches keeps favorite signals', () {
      profile.addFavorite('store-1', ['food.bar']);
      profile.addSearch(Entry('a'), typedCategory: 'food.cafe');
      profile.addSearch(Entry('b'), appliedCategory: 'food.bakery');

      profile.clearSearches();

      expect(profile.preferredCategories, ['food.bar']);
    });

    test('removing an unknown source is a no-op', () {
      profile.addFavorite('store-1', ['food.bar']);

      profile.removeFavorite('store-2');
      profile.removeSearch(Entry('a'));

      expect(profile.preferredCategories, ['food.bar']);
    });

    test('output never carries a store ID or anything but v1 IDs', () {
      profile.addFavorite('food.cafe-store', ['food.cafe', 'Taipei']);
      profile.addSearch(
        Entry('North Gate Coffee'),
        appliedCategory: 'food.bar',
      );

      expect(
        profile.preferredCategories,
        everyElement(isIn(preferenceCategories)),
      );
      expect(profile.preferredCategories, ['food.cafe', 'food.bar']);
    });
  });
}
