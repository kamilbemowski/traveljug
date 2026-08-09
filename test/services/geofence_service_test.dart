import 'package:flutter_test/flutter_test.dart';
import 'package:native_geofence/native_geofence.dart';

import 'package:travelapp/services/geofence_service.dart';

void main() {
  group('NotificationScope', () {
    test('constants are defined', () {
      expect(NotificationScope.today, 'today');
      expect(NotificationScope.trip, 'trip');
    });
  });

  group('Geofence data model', () {
    test('Geofence created with valid coordinates', () {
      final geofence = Geofence(
        id: 'attraction_1',
        location: const Location(latitude: 48.8584, longitude: 2.2945),
        radiusMeters: 500,
        triggers: {GeofenceEvent.enter},
        iosSettings: const IosGeofenceSettings(initialTrigger: false),
        androidSettings: const AndroidGeofenceSettings(
          initialTriggers: {GeofenceEvent.enter},
        ),
      );
      expect(geofence.id, 'attraction_1');
      expect(geofence.radiusMeters, 500);
      expect(geofence.triggers, {GeofenceEvent.enter});
    });

    test('GeofenceCallbackParams has expected shape', () {
      final location = const Location(latitude: 48.0, longitude: 2.0);
      final geofence = ActiveGeofence(
        id: 'test',
        location: location,
        radiusMeters: 100,
        triggers: {GeofenceEvent.enter},
        androidSettings: null,
      );
      final params = GeofenceCallbackParams(
        geofences: [geofence],
        event: GeofenceEvent.enter,
        location: location,
      );
      expect(params.event, GeofenceEvent.enter);
      expect(params.geofences.first.id, 'test');
    });
  });
}
