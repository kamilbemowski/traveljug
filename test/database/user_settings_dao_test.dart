import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:travelapp/database/app_database.dart';
import 'package:travelapp/database/daos/user_settings_dao.dart';

void main() {
  late AppDatabase db;
  late UserSettingsDao dao;

  setUp(() async {
    db = AppDatabase(NativeDatabase.memory());
    await db.customStatement('PRAGMA foreign_keys = ON');
    setTestDatabase(db);
    dao = UserSettingsDao(db);
  });

  tearDown(() async {
    clearTestDatabase();
    await db.close();
  });

  test('getSettings returns defaults on first call', () async {
    final settings = await dao.getSettings();
    expect(settings.notificationsEnabled, false);
    expect(settings.notificationScope, 'today');
    expect(settings.notificationRadiusMeters, 500);
  });

  test('getSettings returns same row on second call', () async {
    final first = await dao.getSettings();
    final second = await dao.getSettings();
    expect(first.id, second.id);
  });

  test('updateSettings roundtrip', () async {
    await dao.updateSettings(notificationsEnabled: true);
    var s = await dao.getSettings();
    expect(s.notificationsEnabled, true);
    expect(s.notificationScope, 'today'); // unchanged

    await dao.updateSettings(
      notificationScope: 'trip',
      notificationRadiusMeters: 1000,
    );
    s = await dao.getSettings();
    expect(s.notificationScope, 'trip');
    expect(s.notificationRadiusMeters, 1000);
    expect(s.notificationsEnabled, true); // unchanged

    await dao.updateSettings(notificationsEnabled: false);
    s = await dao.getSettings();
    expect(s.notificationsEnabled, false);
  });
}
