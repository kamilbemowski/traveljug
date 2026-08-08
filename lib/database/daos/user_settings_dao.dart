import 'package:drift/drift.dart';

import '../app_database.dart';
import '../tables.dart';

part 'user_settings_dao.g.dart';

@DriftAccessor(tables: [UserSettings])
class UserSettingsDao extends DatabaseAccessor<AppDatabase>
    with _$UserSettingsDaoMixin {
  UserSettingsDao(super.db);

  /// Returns the single settings row, creating it with defaults if missing.
  Future<UserSetting> getSettings() async {
    final rows = await select(userSettings).get();
    if (rows.isEmpty) {
      await into(userSettings).insert(
        UserSettingsCompanion.insert(
          notificationsEnabled: const Value(false),
          notificationScope: const Value('today'),
          notificationRadiusMeters: const Value(500),
        ),
      );
      return (await select(userSettings).getSingle());
    }
    return rows.first;
  }

  /// Partially updates settings. Only non-null fields are changed.
  Future<void> updateSettings({
    bool? notificationsEnabled,
    String? notificationScope,
    int? notificationRadiusMeters,
  }) async {
    final rows = await select(userSettings).get();
    if (rows.isEmpty) {
      await getSettings(); // Create default row.
    }
    await (update(userSettings)..where((s) => s.id.equals(1))).write(
      UserSettingsCompanion(
        notificationsEnabled:
            Value.absentIfNull(notificationsEnabled),
        notificationScope:
            Value.absentIfNull(notificationScope),
        notificationRadiusMeters:
            Value.absentIfNull(notificationRadiusMeters),
      ),
    );
  }
}
