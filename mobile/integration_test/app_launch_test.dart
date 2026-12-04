import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:store_discovery/main.dart' as app;

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('app launches into the discovery shell', (tester) async {
    app.main();
    await tester.pumpAndSettle();

    // main() follows the device locale: English, or zh-TW.
    expect(
      find.textContaining(RegExp(r'^(Store Discovery|店家探索)$')),
      findsOneWidget,
    );
    expect(find.textContaining(RegExp(r'^(Search|搜尋)$')), findsOneWidget);
  });
}
