import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:travelapp/database/app_database.dart';
import 'package:travelapp/database/daos/user_settings_dao.dart';
import 'package:travelapp/screens/settings_screen.dart';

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

  testWidgets('renders with defaults', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(home: SettingsScreen()),
    );
    await tester.pumpAndSettle();

    expect(find.text('Settings'), findsOneWidget);
    expect(find.text('GPS notifications'), findsOneWidget);
    // Toggle should be off by default.
    final toggle = tester.widget<SwitchListTile>(
      find.byType(SwitchListTile).first,
    );
    expect(toggle.value, false);
  });

  testWidgets('changing settings persists via DAO', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(home: SettingsScreen()),
    );
    await tester.pumpAndSettle();

    // Enable notifications.
    final toggle = find.byType(Switch);
    await tester.tap(toggle);
    await tester.pumpAndSettle();

    final s = await dao.getSettings();
    expect(s.notificationsEnabled, true);
  });
}
