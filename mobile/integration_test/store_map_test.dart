import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:integration_test/integration_test.dart';
import 'package:store_discovery/api/discovery_api_client.dart';
import 'package:store_discovery/map/store_map_view.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  // CI builds without a Maps key, so this runs the empty-key path. A native
  // crash in the Maps SDK ends the app process and fails the test.
  testWidgets(
    'store map renders without a Maps key',
    (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: StoreMapView(
              coordinates: StoreCoordinates(
                latitude: 25.0339,
                longitude: 121.5645,
              ),
              markerId: 'sample-1',
              markerTitle: 'Sample store',
              semanticsLabel: 'Map of Sample store',
            ),
          ),
        ),
      );
      // pump(duration) does not wait in an integration test. The Maps SDK
      // checks its key on a native callback, so give it real time to run.
      for (var i = 0; i < 10; i++) {
        await Future<void>.delayed(const Duration(seconds: 1));
        await tester.pump();
      }

      expect(find.byType(GoogleMap), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
    timeout: const Timeout(Duration(minutes: 2)),
  );
}
