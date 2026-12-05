import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:island_link/fit.dart';
import 'package:island_link/screens/gym.dart';

void main() {
  testWidgets('new exercise: + Set adds a row and typed kg / reps stick', (tester) async {
    await tester.binding.setSurfaceSize(const Size(420, 1400));
    await tester.pumpWidget(
      MaterialApp(
        home: GymScreen(day: '2026-12-05', data: FitData.parse('{"log":"","plan":null}')),
      ),
    );
    await tester.tap(find.text('Add exercise'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.descendant(of: find.byType(BottomSheet), matching: find.byType(TextField)),
      'bench press',
    );
    await tester.pumpAndSettle();
    await tester.tap(find.descendant(of: find.byType(ListTile), matching: find.text('bench press')));
    await tester.pumpAndSettle();
    expect(find.text('Set 1'), findsOneWidget);

    await tester.enterText(find.widgetWithText(TextFormField, 'kg').first, '60');
    await tester.enterText(find.widgetWithText(TextFormField, 'reps').first, '5');
    await tester.tap(find.text('Set'));
    await tester.pumpAndSettle();
    expect(find.text('Set 2'), findsOneWidget);
    expect(find.text('60'), findsNWidgets(2)); // the new row copies the one above
    expect(find.text('5'), findsNWidgets(2));
  });

  testWidgets('a name not on the list: Add "…" button, Enter keeps exactly what was typed', (tester) async {
    await tester.binding.setSurfaceSize(const Size(420, 1400));
    await tester.pumpWidget(
      MaterialApp(
        home: GymScreen(day: '2026-12-05', data: FitData.parse('{"log":"","plan":null}')),
      ),
    );
    await tester.tap(find.text('Add exercise'));
    await tester.pumpAndSettle();
    final box = find.descendant(of: find.byType(BottomSheet), matching: find.byType(TextField));
    await tester.enterText(box, 'Smith  Machine Shrug');
    await tester.pump();
    expect(find.text('Add "smith machine shrug"'), findsOneWidget);
    await tester.enterText(box, 'incline chest');
    await tester.pump();
    expect(find.text('incline chest press machine'), findsOneWidget); // words in any place match
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(find.text('incline chest'), findsOneWidget); // Enter = what you typed, not the one hit
  });
}
