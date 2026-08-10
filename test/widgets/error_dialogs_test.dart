import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:travelapp/widgets/error_dialogs.dart';

void main() {
  test('AiError enum has all four variants', () {
    expect(AiError.values.length, 4);
    expect(AiError.values, contains(AiError.network));
    expect(AiError.values, contains(AiError.rateLimited));
    expect(AiError.values, contains(AiError.badResponse));
    expect(AiError.values, contains(AiError.noFreeModels));
  });

  test('aiErrorInfo returns title and message for each variant', () {
    for (final error in AiError.values) {
      final info = aiErrorInfo(error);
      expect(info.title, isNotEmpty);
      expect(info.message, isNotEmpty);
    }
  });

  testWidgets('showAiErrorDialog shows title, message, and action buttons',
      (tester) async {
    // Wrap in a Builder so we have a context for the dialog.
    await tester.pumpWidget(MaterialApp(
      home: Builder(
        builder: (context) => ElevatedButton(
          onPressed: () => showAiErrorDialog(context, AiError.network),
          child: const Text('Trigger'),
        ),
      ),
    ));

    // Open the dialog.
    await tester.tap(find.text('Trigger'));
    await tester.pumpAndSettle();

    // Dialog content should be visible.
    final info = aiErrorInfo(AiError.network);
    expect(find.text(info.title), findsOneWidget);
    expect(find.text(info.message), findsOneWidget);
    expect(find.text('Cancel'), findsOneWidget);
    expect(find.text('Retry'), findsOneWidget);
  });

  testWidgets('showAiErrorDialog Retry returns true', (tester) async {
    bool? returned;
    await tester.pumpWidget(MaterialApp(
      home: Builder(
        builder: (context) => ElevatedButton(
          onPressed: () async {
            returned = await showAiErrorDialog(context, AiError.rateLimited);
          },
          child: const Text('Trigger'),
        ),
      ),
    ));

    await tester.tap(find.text('Trigger'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();

    expect(returned, true);
  });

  testWidgets('showAiErrorDialog Cancel returns false', (tester) async {
    bool? returned;
    await tester.pumpWidget(MaterialApp(
      home: Builder(
        builder: (context) => ElevatedButton(
          onPressed: () async {
            returned = await showAiErrorDialog(context, AiError.badResponse);
          },
          child: const Text('Trigger'),
        ),
      ),
    ));

    await tester.tap(find.text('Trigger'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();

    expect(returned, false);
  });
}
