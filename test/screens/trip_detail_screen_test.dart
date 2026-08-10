import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:drift/native.dart';

import 'package:travelapp/database/app_database.dart';
import 'package:travelapp/database/daos/attraction_dao.dart';
import 'package:travelapp/database/daos/trip_dao.dart';
import 'package:travelapp/database/tables.dart';
import 'package:travelapp/models/timeline_day.dart';
import 'package:travelapp/screens/trip_detail_screen.dart';
import 'package:travelapp/services/open_router_service.dart';
import 'package:travelapp/services/pace_config.dart';

/// Widget tests for S-05 intensity bar and Keep Together toggle.
void main() {
  late AppDatabase db;

  setUp(() async {
    db = AppDatabase(NativeDatabase.memory());
    await db.customStatement('PRAGMA foreign_keys = ON');
    setTestDatabase(db);
  });

  tearDown(() async {
    clearTestDatabase();
    await db.close();
  });

  Future<Trip> seedTripWithAttractions() async {
    final tripDao = TripDao(db);
    final attrDao = AttractionDao(db);
    final id = await tripDao.createTrip(
      name: 'Test Trip',
      destination: 'Paris',
      startDate: DateTime(2026, 8, 1),
      endDate: DateTime(2026, 8, 2),
    );
    await attrDao.createAttraction(
      name: 'Louvre', durationMin: 120, tripId: id,
      category: AttractionCategory.museum, priority: 0,
    );
    await attrDao.createAttraction(
      name: 'Eiffel Tower', durationMin: 90, tripId: id, priority: 1,
    );
    return (await tripDao.getTripById(id))!;
  }

  testWidgets('S-05: timeline renders with day sections and lock toggle',
      (tester) async {
    final trip = await seedTripWithAttractions();

    await tester.pumpWidget(MaterialApp(
      home: TripDetailScreen(trip: trip),
    ));
    await tester.pumpAndSettle();

    // Day header with lock toggle should be visible.
    expect(find.textContaining('Day 1'), findsOneWidget);

    // Lock open icon visible (toggle starts unlocked).
    expect(find.byIcon(Icons.lock_open), findsWidgets);

    // Overstuffing banner not shown for 2 attractions on 2 days.
    expect(find.text('This day is overstuffed'), findsNothing);
  });

  testWidgets('S-05: overstuffing shown for packed 1-day trip', (tester) async {
    final tripDao = TripDao(db);
    final attrDao = AttractionDao(db);
    final id = await tripDao.createTrip(
      name: 'Packed Trip',
      destination: 'London',
      startDate: DateTime(2026, 8, 1),
      endDate: DateTime(2026, 8, 1),
    );
    for (var i = 0; i < 10; i++) {
      await attrDao.createAttraction(
        name: 'Attr $i', durationMin: 120, tripId: id,
      );
    }
    final trip = (await tripDao.getTripById(id))!;

    await tester.pumpWidget(MaterialApp(
      home: TripDetailScreen(trip: trip),
    ));
    await tester.pumpAndSettle();

    // Overstuffing warning visible for packed day.
    expect(find.text('This day is overstuffed'), findsOneWidget);

    // Lock toggle visible.
    final lockButtons = find.byIcon(Icons.lock_open);
    expect(lockButtons, findsWidgets);
  });

  testWidgets('S-09: isActive toggle visible only when trip has dates',
      (tester) async {
    final trip = await seedTripWithAttractions();

    await tester.pumpWidget(MaterialApp(
      home: TripDetailScreen(trip: trip),
    ));
    await tester.pumpAndSettle();

    // Trip has dates → toggle should be visible.
    expect(find.text('Active trip'), findsOneWidget);
  });

  testWidgets('S-09: isActive toggle calls updateTrip', (tester) async {
    final trip = await seedTripWithAttractions();

    await tester.pumpWidget(MaterialApp(
      home: TripDetailScreen(trip: trip),
    ));
    await tester.pumpAndSettle();

    // Tap the switch.
    final toggle = find.byType(Switch);
    expect(toggle, findsOneWidget);
    await tester.tap(toggle);
    await tester.pumpAndSettle();

    // Verify toggle was flipped by reading back from DB.
    final tripDao = TripDao(db);
    final updated = await tripDao.getTripById(trip.id);
    expect(updated!.isActive, true);
  });

  testWidgets('S-11: suggest button visible on day with free time',
      (tester) async {
    final trip = await seedTripWithAttractions();

    await tester.pumpWidget(MaterialApp(
      home: TripDetailScreen(trip: trip),
    ));
    await tester.pumpAndSettle();

    // Day has low intensity (2 attractions over 2 days) → suggest button visible.
    expect(find.byIcon(Icons.auto_awesome), findsOneWidget);
  });

  testWidgets('S-11: suggest button hidden on overstuffed day',
      (tester) async {
    final tripDao = TripDao(db);
    final attrDao = AttractionDao(db);
    final id = await tripDao.createTrip(
      name: 'Packed',
      destination: 'Rome',
      startDate: DateTime(2026, 8, 1),
      endDate: DateTime(2026, 8, 1),
    );
    for (var i = 0; i < 10; i++) {
      await attrDao.createAttraction(
          name: 'Attr $i', durationMin: 120, tripId: id);
    }
    final trip = (await tripDao.getTripById(id))!;

    await tester.pumpWidget(MaterialApp(
      home: TripDetailScreen(trip: trip),
    ));
    await tester.pumpAndSettle();

    // Day is overstuffed (high intensity) → suggest button hidden.
    expect(find.byIcon(Icons.auto_awesome), findsNothing);
  });

  testWidgets('S-11: empty state shows suggest button when no attractions',
      (tester) async {
    final tripDao = TripDao(db);
    final id = await tripDao.createTrip(
      name: 'Empty Trip',
      destination: 'Berlin',
      startDate: DateTime(2026, 8, 10),
      endDate: DateTime(2026, 8, 15),
    );
    final trip = (await tripDao.getTripById(id))!;

    await tester.pumpWidget(MaterialApp(
      home: TripDetailScreen(trip: trip),
    ));
    await tester.pumpAndSettle();

    // Empty state with suggest button.
    expect(find.text('Suggest attractions'), findsOneWidget);
  });

  testWidgets('S-11: AI dialog shows loading then results', (tester) async {
    // Set up mock that returns canned suggestions.
    final mock = _MockOpenRouterService();
    setTestOpenRouterService(mock);

    final trip = await seedTripWithAttractions();

    await tester.pumpWidget(MaterialApp(
      home: TripDetailScreen(trip: trip),
    ));
    await tester.pumpAndSettle();

    // Tap the suggest button.
    await tester.tap(find.byIcon(Icons.auto_awesome));
    await tester.pump();

    // Dialog should appear with loading state.
    expect(find.text('Asking AI for suggestions...'), findsOneWidget);

    // Let the mock resolve.
    await tester.pumpAndSettle();

    // Should see suggestion results.
    expect(find.text('Mock Museum'), findsOneWidget);
    expect(find.text('Mock Restaurant'), findsOneWidget);
  });

  testWidgets('S-11: recalculate button visible with 2+ attractions',
      (tester) async {
    final tripDao = TripDao(db);
    final attrDao = AttractionDao(db);
    final id = await tripDao.createTrip(
      name: 'Recalc Test',
      destination: 'Tokyo',
      startDate: DateTime(2026, 8, 1),
      endDate: DateTime(2026, 8, 1),
    );
    await attrDao.createAttraction(name: 'A', durationMin: 60, tripId: id);
    await attrDao.createAttraction(name: 'B', durationMin: 60, tripId: id);
    final trip = (await tripDao.getTripById(id))!;

    await tester.pumpWidget(MaterialApp(
      home: TripDetailScreen(trip: trip),
    ));
    await tester.pumpAndSettle();

    // 2 attractions → recalculate button visible.
    expect(find.byIcon(Icons.auto_fix_high), findsOneWidget);
  });

  testWidgets('S-11: recalculate button hidden with 1 attraction',
      (tester) async {
    final tripDao = TripDao(db);
    final attrDao = AttractionDao(db);
    final id = await tripDao.createTrip(
      name: 'Single',
      destination: 'Osaka',
      startDate: DateTime(2026, 8, 1),
      endDate: DateTime(2026, 8, 1),
    );
    await attrDao.createAttraction(name: 'Only', durationMin: 60, tripId: id);
    final trip = (await tripDao.getTripById(id))!;

    await tester.pumpWidget(MaterialApp(
      home: TripDetailScreen(trip: trip),
    ));
    await tester.pumpAndSettle();

    // 1 attraction → recalculate button hidden.
    expect(find.byIcon(Icons.auto_fix_high), findsNothing);
  });
}

/// Mock OpenRouterService that returns canned suggestions without HTTP.
class _MockOpenRouterService extends OpenRouterService {
  _MockOpenRouterService() : super(apiKey: 'test-key');

  @override
  Future<SuggestionsResult> suggestForDay({
    required Trip trip,
    required TimelineDay day,
    required List<Attraction> existingAttractions,
    required PaceConfig pace,
  }) async {
    return SuggestionsResult(attractions: [
      const SuggestionAttraction(
        name: 'Mock Museum',
        category: 'museum',
        estimatedDurationMin: 90,
        reason: 'A great museum for testing',
        priceTier: 'cheap',
        placeName: 'Mock Museum, Paris',
      ),
      const SuggestionAttraction(
        name: 'Mock Restaurant',
        category: 'restaurant',
        estimatedDurationMin: 60,
        reason: 'Delicious test food',
        priceTier: 'cheap',
      ),
    ]);
  }
}
