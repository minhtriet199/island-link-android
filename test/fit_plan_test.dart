import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:island_link/fit.dart';
import 'package:island_link/main.dart' show messenger;
import 'package:island_link/screens/fit_plan.dart';

String store(List<Map<String, Object?>> lines, Map<String, Object?> plan) =>
    jsonEncode({'log': lines.map(jsonEncode).join('\n'), 'plan': jsonEncode(plan)});

/// Records what the app hands to the native side (Claude app text, messages to the PC).
List<(String, String)> mockNative() {
  final calls = <(String, String)>[];
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
    const MethodChannel('island_link/link'),
    (call) async {
      calls.add((call.method, '${call.arguments}'));
      return true;
    },
  );
  return calls;
}

Widget app(Widget home) => MaterialApp(
  scaffoldMessengerKey: messenger,
  home: Scaffold(body: home),
);

void main() {
  final now = DateTime.now();
  final today = isoDay(now), yesterday = isoDay(now.subtract(const Duration(days: 1)));
  final plan = {
    'goalKg': 70,
    'kcal': 2200,
    'protein': 160,
    'waterMl': 2500,
    'steps': 8000,
    'lateHour': 21,
    'startDay': yesterday,
    'days': {
      today: {'kcal': 1900, 'note': 'light day'},
    },
  };
  final d = FitData.parse(
    store([
      {'id': 'a', 'mod': 1, 'day': yesterday, 'time': '20:00', 'k': 'food', 'name': 'pizza', 'kcal': 1800, 'prot': 60},
    ], plan),
  );

  test('brief: picked days in full (each food + that day\'s plan) and the question', () {
    final b = Fit.brief(d, days: [today, yesterday], ask: 'What now?');
    expect(b, contains('$yesterday ('));
    expect(b, contains('  - 20:00 pizza 1800 kcal 60 g'));
    expect(b, contains('plan for this day: {"kcal":1900,"note":"light day"}'));
    expect(b.indexOf(yesterday, b.indexOf('in full')), lessThan(b.indexOf('$today (')));
    expect(b.trimRight(), endsWith('What now?'));
    expect(Fit.brief(d), isNot(contains('in full')));
  });

  testWidgets('Ask coach: pick Yesterday + Plan today → Claude gets the day and the ask', (tester) async {
    final calls = mockNative();
    await tester.pumpWidget(app(AskCoachSheet(d: d)));
    await tester.tap(find.text('Yesterday'));
    await tester.tap(find.text('Plan today'));
    await tester.pump();
    await tester.tap(find.text('Open in Claude'));
    await tester.pump();
    final text = calls.singleWhere((c) => c.$1 == 'askClaude').$2;
    expect(text, contains('pizza 1800 kcal'));
    expect(text, contains('Make my plan for TODAY'));
  });

  testWidgets('Plan: a day plan is sent as days.{date} only, so other days stay', (tester) async {
    final calls = mockNative();
    await tester.binding.setSurfaceSize(const Size(420, 1400));
    await tester.pumpWidget(app(PlanScreen(d: d)));
    expect(find.textContaining('light day'), findsOneWidget);
    await tester.tap(find.text('Today'));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextField, 'kcal'), '2000');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    final sent = jsonDecode(calls.singleWhere((c) => c.$1 == 'fitPlan').$2) as Map<String, dynamic>;
    expect(sent, {
      'days': {
        today: {'kcal': 2000, 'note': 'light day'},
      },
    }); // queued on the phone, so it saves even with the PC away
  });
}
