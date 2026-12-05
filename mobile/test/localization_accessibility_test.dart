import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:store_discovery/api/discovery_api_client.dart';
import 'package:store_discovery/l10n/app_localizations.dart';
import 'package:store_discovery/main.dart';

void main() {
  test('supports Traditional Chinese and English fallback', () {
    expect(AppLocalizations(const Locale('zh', 'TW')).queryLabel, '想找什麼？');
    expect(
      AppLocalizations(const Locale('ja')).queryLabel,
      'What are you looking for?',
    );
  });

  test('explains results only with localized templates', () {
    final zh = AppLocalizations(const Locale('zh', 'TW'));
    final en = AppLocalizations(const Locale('en'));
    const reasons = [
      CategoryMatchReason('food.cafe'),
      KeywordInNameReason('coffee'),
    ];

    expect(zh.reasonsLine(reasons), '符合：咖啡廳 · 名稱含「coffee」');
    expect(en.reasonsLine(reasons), 'Matches: Cafe · Name contains "coffee"');
    expect(en.reasonsLine(const [CategoryMatchReason('ramen_shop')]), isEmpty);
    expect(en.reasonsLine(const []), isEmpty);
    expect(
      zh.rankingSummary(RankingStrategy.openStateThenDistance),
      '依營業中優先，再依距離由近到遠排序',
    );
    expect(
      en.rankingSummary(RankingStrategy.openStateThenDistance),
      'Open stores first, then nearest first',
    );
    expect(en.rankingSummary(RankingStrategy.other), isEmpty);
  });

  testWidgets('exposes localized labels to screen readers', (tester) async {
    await tester.pumpWidget(
      const StoreDiscoveryApp(locale: Locale('zh', 'TW')),
    );

    expect(find.text('店家探索'), findsOneWidget);
    expect(find.bySemanticsLabel('使用我的位置'), findsOneWidget);
    expect(find.bySemanticsLabel('想找什麼？'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
