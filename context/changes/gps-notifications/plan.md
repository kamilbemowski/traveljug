# GPS Proximity Notifications — Implementation Plan

## Overview

Add geofencing-based proximity notifications. When the user is near a saved attraction,
the app sends a local notification: "You're near [attraction name]". Uses `native_geofence`
(MIT, 10.5k weekly downloads, wraps Android GeofencingClient + iOS CLLocationManager).

Introduces a simple user settings system (new Drift table + SettingsScreen) for
notification scope, radius, and enable/disable. Settings are intentionally minimal —
designed for future expansion.

## Current State Analysis

- **Attractions with coordinates** exist (S-08 Map Search via `flutter_places_sdk`)
- **Trip selection logic** exists (`TripSelectionService` from S-09) — can resolve active trip
- **Database** v6 schema: Trips, Attractions, TimelineOverrides. No user preferences table.
- **No settings/preferences system** — user preferences don't exist yet
- **No geofencing** — only `geolocator` is indirectly used through `google_maps_flutter`

### Key Discoveries:

- `native_geofence` 1.3.1 (MIT, Jun 2026) is the only actively maintained Flutter geofencing
  package. Wraps native `GeofencingClient` (Android) and `CLLocationManager` (iOS).
- Android limits: max 100 geofences per app, min radius ~100m. Events via network location
  provider (low power). Background events arrive ~every 2 min.
- `ACCESS_BACKGROUND_LOCATION` required for killed-state delivery on Android 10+.
- Emulator needs Google Maps open in background to trigger geofence events.
- `permission_handler` already available as transitive dependency (via `native_geofence`).

## Desired End State

- User opens Settings from trip list → sets notification scope (today/all), radius (500m default),
  and enables notifications
- App registers geofences for attractions with coordinates in the configured scope
- When user enters the radius of an attraction, a local notification fires
- Max 1 notification per attraction per day (no spam)
- Notifications work when app is in background or killed
- Geofences re-register after device reboot (via `BOOT_COMPLETED` in native_geofence)

## What We're NOT Doing

- No iOS support in this slice (Android only — iOS deferred)
- No navigation action from notification (S-09 handles that from AA)
- No multi-trip support (only active trip or today scope)
- No geofences for attractions without coordinates (silently skipped)
- No advanced settings (schedule, quiet hours, zone-based) — SettingsScreen is designed for
  future expansion

## Critical Implementation Details

- **Geofence re-registration**: Android kills geofences on reboot. `native_geofence`
  handles `BOOT_COMPLETED` re-registration internally — no custom `BroadcastReceiver` needed.
- **Emulator testing**: Geofence events won't fire on emulator unless Google Maps (or another
  location-reading app) is open. Use `adb emu geo fix <lon> <lat>` to simulate location.
  Real device required for background/killed-state testing.
- **Permissions ordering**: Android requires foreground location permission FIRST, then
  background. Can't request both at once — the plan phases this correctly.
- **iOS double-event after reboot**: `native_geofence` README notes iOS fires the first
  geofence event twice after device reboot. The daily dedup logic (max 1 notification
  per attraction per day) handles this automatically — no extra iOS-specific code needed.

## Phase 1: Settings schema

### Overview

Add a `user_settings` table to Drift with columns for notification scope, radius, and
enabled state. Bump schema to v7. Create DAO for reading/writing settings.
Default values: enabled=false, scope=today, radius=500.

### Changes Required:

#### 1. Add UserSettings table

**File**: `lib/database/tables.dart`

**Intent**: New table for user preferences — starts with GPS notification settings,
designed for future expansion (new columns can be added without schema changes).

**Contract**:
- Table `UserSettings` with columns: `id` (int, PK), `notificationsEnabled` (bool, default false), `notificationScope` (text, default 'today'), `notificationRadiusMeters` (int, default 500)
- Single-row table — `id` is always 1 (enforced by DAO)
- Define `NotificationScope` constants (`today` / `trip`) in `lib/services/geofence_service.dart` — fallback to `today` if unknown value read from DB

#### 2. Bump schema and add migration

**File**: `lib/database/app_database.dart`

**Intent**: Migrate from v6 to v7 — create the `user_settings` table.

**Contract**:
- Schema version: 6 → 7
- Migration: `if (from < 7) { await m.createTable(userSettings); }`
  followed by inserting the default row
- Add `UserSettings` to `@DriftDatabase(tables: [...])` annotation

#### 3. Create UserSettingsDao

**File**: `lib/database/daos/user_settings_dao.dart` (new)

**Intent**: Read and write user settings. Single-row pattern — upsert id=1.

**Contract**:
- `Future<UserSetting> getSettings()` — returns the single row (creates default if missing)
- `Future<void> updateSettings({bool? enabled, String? scope, int? radius})` — partial update
- DAO generation: `dart run build_runner build`

#### 4. Regenerate Drift code

**File**: `lib/database/app_database.g.dart`, `lib/database/daos/user_settings_dao.g.dart`

**Contract**: `dart run build_runner build`

### Success Criteria:

#### Automated Verification:

- `dart run build_runner build` succeeds
- `flutter analyze` passes
- `flutter test` — all 90 existing tests pass
- New DAO test: `getSettings()` returns defaults on first call
- New DAO test: `updateSettings(enabled: true)` → `getSettings().enabled == true`
- Migration test: v6 DB → open → user_settings table exists with defaults

#### Manual Verification:

- App opens without migration error
- Settings persist across app restart

---

## Phase 2: Settings screen

### Overview

Create a new `SettingsScreen` accessible from the trip list screen (gear icon in AppBar).
Simple UI: enable/disable toggle, notification scope dropdown (today/whole trip), radius
slider or text field. Reads and writes via `UserSettingsDao`.

### Changes Required:

#### 1. New SettingsScreen

**File**: `lib/screens/settings_screen.dart` (new)

**Intent**: Simple settings UI for GPS notifications. Designed as a starting point —
easy to add more settings in future slices.

**Contract**:
- `SettingsScreen` extends `StatefulWidget`
- `SwitchListTile` for enable/disable
- `DropdownButtonFormField` for scope: "Today only" / "Whole active trip"
- `TextFormField` or `Slider` for radius (100–2000m, step 100m)
- Loads settings from `UserSettingsDao` in `initState`
- Saves on change via `UserSettingsDao.updateSettings()`
- Accessible from trip list AppBar: `IconButton(icon: Icons.settings, onPressed: → SettingsScreen)`

#### 2. Wire into trip list screen

**File**: `lib/screens/trip_list_screen.dart`

**Intent**: Add gear icon to AppBar that navigates to SettingsScreen.

**Contract**:
- Add `IconButton(icon: Icon(Icons.settings))` to AppBar actions
- `Navigator.push(context, MaterialPageRoute(builder: (_) => SettingsScreen()))`

### Success Criteria:

#### Automated Verification:

- `flutter analyze` passes
- All existing tests pass
- New widget test: SettingsScreen renders with defaults (disabled, today, 500m)
- New widget test: changing settings persists via DAO

#### Manual Verification:

- Gear icon visible in trip list AppBar
- Settings screen opens, changes persist after closing and reopening
- Settings persist after app restart

---

## Phase 3: Geofence service

### Overview

Create `GeofenceService` that reads settings from DB, fetches attractions with coordinates
(based on configured scope), registers geofences via `native_geofence`, and handles
enter/exit events. De-duplicates notifications: max 1 per attraction per day.

### Changes Required:

#### 1. Add native_geofence and permission_handler dependencies

**File**: `pubspec.yaml`

**Contract**:
```yaml
dependencies:
  native_geofence: ^1.3.1
  permission_handler: ^11.0.0
```

#### 2. Create GeofenceService

**File**: `lib/services/geofence_service.dart` (new)

**Intent**: Core geofencing logic — registration, event handling, notification dispatch.

**Contract**:
- `static Future<void> initialize()` — called at app startup, sets up event stream
- `static Future<void> refreshGeofences()` — reads settings + attractions, registers fences:
  1. If notifications disabled: remove all geofences, return
  2. Load scope from settings (today vs whole trip)
  3. Fetch attractions via `TripSelectionService` + filter by coordinates presence
  4. Register geofence per attraction: `NativeGeofence.addGeofence(id: attraction.id, lat: ..., lng: ..., radius: <from settings>)`
  5. Remove geofences for attractions no longer in scope
- Event handler: on ENTER → check `_lastNotificationDates[attractionId]` → if not today, show notification via `flutter_local_notifications`, record today's date
- `_lastNotificationDates` stored in memory (cleared on app restart — acceptable: after reboot geofences re-register anyway)
- Initialize `flutter_local_notifications`: create Android notification channel `attraction_alerts` (id: `'attraction_alerts'`, name: `'Attraction Alerts'`) and call `FlutterLocalNotificationsPlugin().initialize()` once in `GeofenceService.initialize()`

#### 3. Add flutter_local_notifications dependency

**File**: `pubspec.yaml`

**Intent**: Show local notifications when geofence triggers. Already standard in Flutter ecosystem.

**Contract**:
```yaml
dependencies:
  flutter_local_notifications: ^18.0.0
```

#### 4. Wire initialization in main.dart

**File**: `lib/main.dart`

**Intent**: Initialize GeofenceService and notification plugin at app startup.

**Contract**:
- Initialize `flutter_local_notifications` plugin
- Call `GeofenceService.initialize()` after DB warmup
- Call `GeofenceService.refreshGeofences()` when settings change (triggered from SettingsScreen)

### Success Criteria:

#### Automated Verification:

- `flutter pub get` + `flutter build apk --debug` succeeds
- `flutter analyze` passes
- All existing 90 tests pass
- New unit test: GeofenceService.refreshGeofences with mock settings
- New unit test: notification dedup (same attraction, same day → not fired twice)

#### Manual Verification:

- [Requires real Android device with Google Play Services]
- Enable notifications in settings → geofences registered (verify in logcat)
- Simulate location near attraction → notification appears
- Notification does NOT fire again for same attraction on same day
- Disable notifications → geofences removed
- Kill app → walk into geofence radius → notification still fires

---

## Phase 4: Permissions flow

### Overview

Request `ACCESS_FINE_LOCATION` and `ACCESS_BACKGROUND_LOCATION` permissions when user
enables GPS notifications. Show explanation dialog first ("TravelJug needs background
location to notify you about nearby attractions even when the app is closed"), then
system permission prompt. Handle "deny" gracefully — disable the toggle.

### Changes Required:

#### 1. Create permission flow

**File**: `lib/services/geofence_service.dart`

**Intent**: Request foreground + background location permissions with explanation.

**Contract**:
- `static Future<bool> requestPermissions()` — returns true if both granted
  1. Check `Permission.location` status
  2. If denied: show explanation dialog
  3. Request `Permission.location` (foreground)
  4. If granted: request `Permission.locationAlways` (background)
  5. Return true only if both granted

#### 3. Update AndroidManifest.xml

**File**: `android/app/src/main/AndroidManifest.xml`

**Intent**: Declare required permissions.

**Contract**:
- Add `<uses-permission android:name="android.permission.ACCESS_FINE_LOCATION"/>`
- Add `<uses-permission android:name="android.permission.ACCESS_BACKGROUND_LOCATION"/>`
- Add `<uses-permission android:name="android.permission.POST_NOTIFICATIONS"/>` (for Android 13+ notification permission)
- Add `<uses-permission android:name="android.permission.RECEIVE_BOOT_COMPLETED"/>` (for geofence re-registration after reboot)

### Success Criteria:

#### Automated Verification:

- `flutter analyze` passes
- All existing 90 tests pass
- `flutter build apk --debug` succeeds

#### Manual Verification:

- [Requires real Android device]
- Enable notifications → explanation dialog appears
- Grant foreground location → background location prompt appears
- Grant both → geofences register successfully
- Deny background → toggle stays off, message shown
- Kill app, walk into geofence → notification fires (background permission working)

---

## Testing Strategy

### Unit Tests:

- `UserSettingsDao`: default values, read/write roundtrip
- `GeofenceService`: notification dedup logic, coordinate filtering, scope resolution
- SettingsScreen widget: renders defaults, persists changes

### Integration Tests:

- Full pipeline: enable settings → refresh geofences → verify correct count registered

### Manual Testing Steps:

1. Open Settings → enable notifications → grant permissions → verify geofences in logcat
2. Simulate location near attraction → verify notification appears
3. Same attraction again → verify NO duplicate notification
4. Different attraction → verify new notification
5. Disable notifications → verify geofences removed
6. Kill app → simulate location → verify background notification
7. Reboot device → verify geofences re-register

## Performance Considerations

- Native geofencing uses network location (low power, ~no battery impact)
- Max 100 geofences — for 5-8 attractions/day, well within limits
- No background polling — events are push from Play Services
- Notification dedup is in-memory O(1) lookup

## Migration Notes

- Schema v6 → v7: creates `user_settings` table, inserts default row
- `native_geofence` and `flutter_local_notifications` are new dependencies
- `permission_handler` may already be a transitive dep — verify
- Android manifest additions are additive — no impact on existing functionality
- Geofences are per-app-per-device — no migration needed for existing data

## References

- native_geofence: https://pub.dev/packages/native_geofence
- Android GeofencingClient: https://developer.android.com/develop/sensors-and-location/location/geofencing
- Background location permissions: https://developer.android.com/develop/sensors-and-location/location/permissions
- TripSelectionService: `lib/services/trip_selection_service.dart`
- Existing DAO pattern: `lib/database/daos/trip_dao.dart`

## Progress

> Convention: `- [ ]` pending, `- [x]` done. Append ` — <commit sha>` when a step lands.

### Phase 1: Settings schema

#### Automated

- [x] 1.1 `dart run build_runner build` succeeds — 436b387
- [x] 1.2 `flutter analyze` passes — 436b387
- [x] 1.3 `flutter test` — all existing tests pass — 436b387
- [x] 1.4 New DAO test: getSettings returns defaults — 436b387
- [x] 1.5 New DAO test: updateSettings roundtrip — 436b387

#### Manual

- [ ] 1.6 App opens without migration error
- [ ] 1.7 Settings persist across app restart

### Phase 2: Settings screen

#### Automated

- [x] 2.1 `flutter analyze` passes — c87532b
- [x] 2.2 All existing tests pass — c87532b
- [x] 2.3 New widget test: SettingsScreen renders with defaults — c87532b
- [x] 2.4 New widget test: changing settings persists via DAO — c87532b

#### Manual

- [ ] 2.5 Gear icon visible in trip list AppBar
- [ ] 2.6 Settings screen opens, changes persist

### Phase 3: Geofence service

#### Automated

- [x] 3.1 — 94dcce1 `flutter pub get` + `flutter build apk --debug` succeeds
- [x] 3.2 — 94dcce1 `flutter analyze` passes
- [x] 3.3 — 94dcce1 All existing tests pass
- [x] 3.4 — 94dcce1 New unit test: GeofenceService.refreshGeofences logic
- [x] 3.5 — 94dcce1 New unit test: notification dedup (same day → not fired twice)

#### Manual

- [ ] 3.6 Enable notifications → geofences registered (check logcat)
- [ ] 3.7 Simulate location near attraction → notification appears
- [ ] 3.8 Same attraction same day → no duplicate
- [ ] 3.9 Kill app → geofence still fires

### Phase 4: Permissions flow

#### Automated

- [x] 4.1 — cb93cf1 `flutter analyze` passes
- [x] 4.2 — cb93cf1 All existing tests pass
- [x] 4.3 — cb93cf1 `flutter build apk --debug` succeeds

#### Manual

- [ ] 4.4 Explanation dialog appears on first enable
- [ ] 4.5 Foreground + background permissions grantable
- [ ] 4.6 Deny background → toggle stays off
- [ ] 4.7 Background notification fires with app killed
