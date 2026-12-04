import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:store_discovery/location/location_service.dart';

class FakeGeolocatorPlatform extends GeolocatorPlatform {
  FakeGeolocatorPlatform({
    this.serviceEnabled = true,
    this.checked = LocationPermission.whileInUse,
    this.afterRequest,
    this.positionError,
  });

  bool serviceEnabled;
  LocationPermission checked;
  LocationPermission? afterRequest;
  Object? positionError;
  int requestCalls = 0;
  int positionCalls = 0;
  LocationSettings? lastSettings;

  @override
  Future<bool> isLocationServiceEnabled() async => serviceEnabled;

  @override
  Future<LocationPermission> checkPermission() async => checked;

  @override
  Future<LocationPermission> requestPermission() async {
    requestCalls++;
    return afterRequest ?? checked;
  }

  @override
  Future<Position> getCurrentPosition({
    LocationSettings? locationSettings,
  }) async {
    positionCalls++;
    lastSettings = locationSettings;
    final error = positionError;
    if (error != null) throw error;
    return Position(
      latitude: 25.0478,
      longitude: 121.5170,
      timestamp: DateTime.utc(2026),
      accuracy: 5,
      altitude: 0,
      altitudeAccuracy: 0,
      heading: 0,
      headingAccuracy: 0,
      speed: 0,
      speedAccuracy: 0,
    );
  }
}

FakeGeolocatorPlatform useFake(FakeGeolocatorPlatform fake) {
  GeolocatorPlatform.instance = fake;
  return fake;
}

Matcher throwsFailure(LocationFailure failure) => throwsA(
  isA<LocationException>().having((e) => e.failure, 'failure', failure),
);

void main() {
  const service = DeviceLocationService();

  test('reports disabled services without asking for permission', () async {
    final fake = useFake(FakeGeolocatorPlatform(serviceEnabled: false));

    await expectLater(
      service.currentLocation(),
      throwsFailure(LocationFailure.servicesDisabled),
    );
    expect(fake.requestCalls, 0);
    expect(fake.positionCalls, 0);
  });

  for (final granted in [
    LocationPermission.whileInUse,
    LocationPermission.always,
  ]) {
    test('reads the position without asking when ${granted.name}', () async {
      final fake = useFake(FakeGeolocatorPlatform(checked: granted));

      final point = await service.currentLocation();

      expect(point.latitude, 25.0478);
      expect(point.longitude, 121.5170);
      expect(fake.requestCalls, 0);
    });
  }

  test('asks once and reads the position when the user grants', () async {
    final fake = useFake(
      FakeGeolocatorPlatform(
        checked: LocationPermission.denied,
        afterRequest: LocationPermission.whileInUse,
      ),
    );

    final point = await service.currentLocation();

    expect(point.latitude, 25.0478);
    expect(fake.requestCalls, 1);
  });

  test('reports a denial without reading the position', () async {
    final fake = useFake(
      FakeGeolocatorPlatform(
        checked: LocationPermission.denied,
        afterRequest: LocationPermission.denied,
      ),
    );

    await expectLater(
      service.currentLocation(),
      throwsFailure(LocationFailure.permissionDenied),
    );
    expect(fake.positionCalls, 0);
  });

  test('reports a permanent denial without asking', () async {
    final fake = useFake(
      FakeGeolocatorPlatform(checked: LocationPermission.deniedForever),
    );

    await expectLater(
      service.currentLocation(),
      throwsFailure(LocationFailure.permissionDeniedForever),
    );
    expect(fake.requestCalls, 0);
  });

  test('reports a platform error as unknown', () async {
    useFake(FakeGeolocatorPlatform(positionError: Exception('platform')));

    await expectLater(
      service.currentLocation(),
      throwsFailure(LocationFailure.unknown),
    );
  });

  test('limits the position read to 15 seconds', () async {
    final fake = useFake(FakeGeolocatorPlatform());

    await service.currentLocation();

    expect(fake.lastSettings?.timeLimit, const Duration(seconds: 15));
  });

  test('reports a timed-out position read as unknown', () async {
    useFake(FakeGeolocatorPlatform(positionError: TimeoutException(null)));

    await expectLater(
      service.currentLocation(),
      throwsFailure(LocationFailure.unknown),
    );
  });
}
