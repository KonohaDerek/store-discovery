import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:store_discovery/location/location_service.dart';
import 'package:store_discovery/main.dart';

class ControlledLocationService implements LocationService {
  int calls = 0;
  Completer<LocationPoint> pending = Completer<LocationPoint>();

  @override
  Future<LocationPoint> currentLocation() {
    calls++;
    return pending.future;
  }
}

const taipeiStation = LocationPoint(latitude: 25.0478, longitude: 121.5170);

Future<void> pumpApp(WidgetTester tester, LocationService? service) {
  return tester.pumpWidget(
    StoreDiscoveryApp(locale: const Locale('en'), locationService: service),
  );
}

ButtonStyleButton button(WidgetTester tester, String label) {
  return tester.widget<ButtonStyleButton>(
    find.ancestor(
      of: find.text(label),
      matching: find.byWidgetPredicate((widget) => widget is ButtonStyleButton),
    ),
  );
}

bool areaFieldEnabled(WidgetTester tester) {
  return tester
          .widget<TextField>(find.widgetWithText(TextField, 'Area'))
          .enabled ??
      true;
}

void main() {
  testWidgets('does not ask for location until the button is tapped', (
    tester,
  ) async {
    final service = ControlledLocationService();
    await pumpApp(tester, service);
    await tester.pumpAndSettle();

    expect(service.calls, 0);

    await tester.tap(find.text('Use my location'));
    await tester.pump();

    expect(service.calls, 1);
  });

  testWidgets('disables location and search while locating', (tester) async {
    final service = ControlledLocationService();
    await pumpApp(tester, service);

    await tester.tap(find.text('Use my location'));
    await tester.pump();

    expect(find.text('Locating…'), findsOneWidget);
    expect(button(tester, 'Locating…').onPressed, isNull);
    expect(button(tester, 'Search').onPressed, isNull);

    service.pending.complete(taipeiStation);
    await tester.pumpAndSettle();

    expect(find.text('Using device location for search.'), findsOneWidget);
    expect(button(tester, 'Use my location').onPressed, isNotNull);
    expect(button(tester, 'Search').onPressed, isNotNull);
  });

  testWidgets('a second tap while locating does not ask again', (tester) async {
    final service = ControlledLocationService();
    await pumpApp(tester, service);

    await tester.tap(find.text('Use my location'));
    await tester.pump();
    await tester.tap(find.text('Locating…'));
    await tester.pump();

    expect(service.calls, 1);

    service.pending.complete(taipeiStation);
    await tester.pumpAndSettle();
  });

  final failures = <(String, Object, String)>[
    (
      'services disabled',
      const LocationException(LocationFailure.servicesDisabled),
      'Location services are disabled. Enter an area instead.',
    ),
    (
      'permission denied',
      const LocationException(LocationFailure.permissionDenied),
      'Location permission denied. Enter an area instead.',
    ),
    (
      'permission denied forever',
      const LocationException(LocationFailure.permissionDeniedForever),
      'Location permission is disabled. Enter an area instead.',
    ),
    (
      'unknown failure',
      const LocationException(LocationFailure.unknown),
      'Unable to read device location. Enter an area instead.',
    ),
    (
      'unexpected error',
      StateError('boom'),
      'Unable to read device location. Enter an area instead.',
    ),
  ];

  for (final (name, error, message) in failures) {
    testWidgets('falls back to a typed area on $name', (tester) async {
      final service = ControlledLocationService();
      await pumpApp(tester, service);

      await tester.tap(find.text('Use my location'));
      await tester.pump();
      service.pending.completeError(error);
      await tester.pumpAndSettle();

      expect(find.text(message), findsOneWidget);
      expect(areaFieldEnabled(tester), isTrue);
    });
  }

  testWidgets('falls back to a typed area when location is not configured', (
    tester,
  ) async {
    await pumpApp(tester, null);

    await tester.tap(find.text('Use my location'));
    await tester.pumpAndSettle();

    expect(
      find.text('Location is not configured. Enter an area instead.'),
      findsOneWidget,
    );
    expect(areaFieldEnabled(tester), isTrue);
  });
}
