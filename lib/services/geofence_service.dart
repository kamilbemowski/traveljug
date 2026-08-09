import 'dart:io' show Platform;

import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:native_geofence/native_geofence.dart';
import 'package:permission_handler/permission_handler.dart';

import '../database/app_database.dart';
import '../database/daos/attraction_dao.dart';
import '../database/daos/trip_dao.dart';
import '../database/daos/user_settings_dao.dart';
import 'trip_selection_service.dart';

/// Constants for notification scope values stored in the DB.
abstract class NotificationScope {
  static const String today = 'today';
  static const String trip = 'trip';
}

/// Manages geofence registration, event handling, and notification dispatch.
class GeofenceService {
  GeofenceService._();

  static final FlutterLocalNotificationsPlugin _notifications =
      FlutterLocalNotificationsPlugin();

  /// Tracks last notification date per attraction to enforce daily dedup.
  static final Map<String, DateTime> _lastNotificationDates = {};

  static bool _initialized = false;

  /// Initialize the notification plugin and geofence service.
  /// Call once at app startup.
  static Future<void> initialize() async {
    if (_initialized) return;
    _initialized = true;

    if (!Platform.isAndroid) return;

    // Create notification channel for Android 8+.
    const androidSettings =
        AndroidInitializationSettings('@mipmap/ic_launcher');
    await _notifications.initialize(
      const InitializationSettings(android: androidSettings),
    );

    await _notifications
        .resolvePlatformSpecificImplementation<
            AndroidFlutterLocalNotificationsPlugin>()
        ?.createNotificationChannel(
          const AndroidNotificationChannel(
            'attraction_alerts',
            'Attraction Alerts',
            description: 'Notifications when near a planned attraction',
            importance: Importance.defaultImportance,
          ),
        );

    // Initialize native_geofence plugin.
    await NativeGeofenceManager.instance.initialize();
  }

  /// Request foreground + background location permissions.
  /// Returns true only if both are granted.
  static Future<bool> requestPermissions() async {
    if (!Platform.isAndroid) return true;

    // Check foreground first.
    var status = await Permission.location.status;
    if (status.isDenied) {
      status = await Permission.location.request();
    }
    if (!status.isGranted) return false;

    // Now background.
    var bgStatus = await Permission.locationAlways.status;
    if (bgStatus.isDenied) {
      bgStatus = await Permission.locationAlways.request();
    }
    return bgStatus.isGranted;
  }

  /// Re-register geofences based on current settings and trip data.
  static Future<void> refreshGeofences() async {
    if (!Platform.isAndroid) return;

    final db = await getDatabase();
    final settingsDao = UserSettingsDao(db);
    final settings = await settingsDao.getSettings();

    // Remove all existing geofences if disabled.
    if (!settings.notificationsEnabled) {
      await NativeGeofenceManager.instance.removeAllGeofences();
      return;
    }

    final tripDao = TripDao(db);
    final attractionDao = AttractionDao(db);

    List<Attraction> attractions;

    if (settings.notificationScope == NotificationScope.trip) {
      final trip =
          await TripSelectionService.resolveForAndroidAuto(tripDao);
      if (trip == null) return;
      attractions = await attractionDao.listAttractionsByTrip(trip.id);
    } else {
      final trip =
          await TripSelectionService.resolveForAndroidAuto(tripDao);
      if (trip == null) return;
      attractions = await attractionDao.listAttractionsByTrip(trip.id);
    }

    final withCoords =
        attractions.where((a) => a.latitude != null && a.longitude != null);

    // Remove old geofences, register new ones.
    await NativeGeofenceManager.instance.removeAllGeofences();
    for (final a in withCoords) {
      final geofence = Geofence(
        id: 'attraction_${a.id}',
        location: Location(
          latitude: a.latitude!,
          longitude: a.longitude!,
        ),
        radiusMeters: settings.notificationRadiusMeters.toDouble(),
        triggers: {GeofenceEvent.enter},
        iosSettings: const IosGeofenceSettings(initialTrigger: false),
        androidSettings: const AndroidGeofenceSettings(
          initialTriggers: {GeofenceEvent.enter},
        ),
      );
      await NativeGeofenceManager.instance.createGeofence(
        geofence,
        _onGeofenceEvent,
      );
    }
  }

  static Future<void> _onGeofenceEvent(
      GeofenceCallbackParams params) async {
    if (params.event != GeofenceEvent.enter) return;

    for (final geofence in params.geofences) {
      final id = geofence.id;
      final parts = id.split('_');
      if (parts.length != 2) continue;
      final attractionId = parts[1];

      final today = DateTime.now();
      final todayDate = DateTime(today.year, today.month, today.day);

      // Daily dedup: max 1 notification per attraction per day.
      final lastDate = _lastNotificationDates[attractionId];
      if (lastDate != null) {
        final lastDay =
            DateTime(lastDate.year, lastDate.month, lastDate.day);
        if (lastDay == todayDate) return;
      }

      _lastNotificationDates[attractionId] = today;

      await _notifications.show(
        attractionId.hashCode,
        'Nearby attraction',
        'You are near a planned attraction',
        const NotificationDetails(
          android: AndroidNotificationDetails(
            'attraction_alerts',
            'Attraction Alerts',
            channelDescription:
                'Notifications when near a planned attraction',
            importance: Importance.defaultImportance,
            priority: Priority.defaultPriority,
          ),
        ),
      );
    }
  }
}
