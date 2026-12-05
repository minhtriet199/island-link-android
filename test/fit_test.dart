import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:island_link/fit.dart';

String store(List<Map<String, Object?>> lines, {Map<String, Object?>? plan}) =>
    jsonEncode({'log': lines.map(jsonEncode).join('\n'), 'plan': jsonEncode(plan), 'pending': 1});

void main() {
  final today = isoDay(DateTime.now());

  test('newest mod per id wins and del hides an entry', () {
    final d = FitData.parse(store([
      {'id': 'a', 'mod': 1, 'day': today, 'time': '10:00', 'k': 'food', 'name': 'pho', 'kcal': 400, 'prot': 25},
      {'id': 'a', 'mod': 2, 'day': today, 'time': '10:00', 'k': 'food', 'name': 'pho', 'kcal': 450, 'prot': 30},
      {'id': 'b', 'mod': 3, 'day': today, 'time': '22:30', 'k': 'food', 'name': 'sting', 'kcal': 130, 'prot': 0},
      {'id': 'b', 'mod': 4, 'day': today, 'time': '22:30', 'k': 'food', 'name': 'sting', 'kcal': 130, 'prot': 0, 'del': true},
    ]));
    final t = d.totals(today);
    expect(t.kcal, 450);
    expect(t.prot, 30);
    expect(d.pending, 1);
  });

  test('plan defaults, file values and one-day overrides', () {
    final d = FitData.parse(store([], plan: {
      'kcal': 2100,
      'days': {today: {'kcal': 1900, 'note': 'rest day'}},
    }));
    expect(d.planFor(today)['kcal'], 1900);
    expect(d.planFor('2000-01-01')['kcal'], 2100);
    expect(d.planFor(today)['protein'], 160); // default
  });

  test('habits count sugar tags, late eating and protein days', () {
    final d = FitData.parse(store([
      {'id': 'p:sting', 'mod': 1, 'k': 'preset', 'name': 'sting', 'kcal': 130, 'prot': 0, 'tags': ['sugar']},
      {'id': 'x', 'mod': 2, 'day': today, 'time': '22:10', 'k': 'food', 'name': 'sting', 'kcal': 130, 'prot': 0},
      {'id': 'y', 'mod': 3, 'day': today, 'time': '12:00', 'k': 'food', 'name': 'chicken', 'kcal': 600, 'prot': 150},
      {'id': 'w', 'mod': 4, 'day': today, 'time': '07:00', 'k': 'weight', 'val': 84.2},
    ]));
    final h = d.habits(DateTime.now());
    expect(h.sugar, 1);
    expect(h.late, 1);
    expect(h.onProt, 1);
    expect(h.streak, 1);
    expect(h.avgKg, 84.2);
    expect(d.presetsByUse.first['name'], 'sting');
  });

  test('coach reply: logs, saves foods, fills name-only foods, ignores junk', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    final sent = <Map<String, dynamic>>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('island_link/link'),
      (call) async {
        if (call.method == 'fitAdd') sent.add(jsonDecode(call.arguments as String) as Map<String, dynamic>);
        return call.method == 'send' ? false : null;
      },
    );
    final d = FitData.parse(store([
      {'id': 'w1', 'mod': 1, 'day': today, 'time': '12:00', 'k': 'food', 'name': 'com-tam', 'kcal': 0, 'prot': 0, 'est': true},
    ]));
    expect(d.waiting.length, 1);
    expect(Fit.brief(d), contains('id w1'));
    const reply = """Nice lunch!
```fit
{"log":[{"k":"food","name":"Pho Bo","kcal":450,"prot":30,"time":"9:05"},{"k":"bogus"}],
 "foods":[{"name":"com tam","kcal":650,"prot":35,"tags":["fried"]}],
 "fix":[{"id":"w1","kcal":650,"prot":35}],
 "plan":{"kcal":2100}}
```""";
    final done = await Fit.importCoach(reply, today, d);
    expect(done, '1 logged · 1 filled in · 1 food saved · plan saved, syncs when your PC connects');
    expect(sent.firstWhere((e) => e['k'] == 'food' && e['name'] == 'pho-bo')['time'], '09:05');
    expect(sent.firstWhere((e) => e['id'] == 'w1')['est'], false);
    expect(sent.firstWhere((e) => e['k'] == 'preset')['tags'], ['fried']);
    expect(await Fit.importCoach('no block here', today, d), isNull);
  });

  test('gym sessions: summary like the PC, last time, best e1RM, open session', () {
    final d = FitData.parse(store([
      {'id': 'g1', 'mod': 1, 'day': '2026-12-01', 'time': '13:00', 'k': 'gym', 'start': '13:00', 'end': '14:00', 'items': [
        {'name': 'bench', 'sets': [{'kg': 60, 'reps': 5}, {'kg': 60, 'reps': 5}, {'kg': 62.5, 'reps': 4}]},
      ]},
      {'id': 'g2', 'mod': 2, 'day': today, 'time': '18:00', 'k': 'gym', 'start': '18:00', 'items': [
        {'name': 'bench', 'sets': [{'kg': 65, 'reps': 3}]},
        {'name': 'treadmill', 'min': 20, 'speed': 6.5, 'incline': 8},
      ], 'note': 'felt strong'},
    ]));
    expect(gymText(d.entries['g1']!), '13:00–14:00 bench 60×5×2 62.5×4');
    expect(gymText(d.entries['g2']!), 'from 18:00 bench 65×3 · treadmill 20 min (6.5 km/h, 8% incline) · felt strong');
    expect(d.openSession(today)?['id'], 'g2');
    expect(d.lastTime('bench', 'g2')?['day'], '2026-12-01');
    expect(d.bestLifts['bench']!.kg, 65); // e1RM 65×3 = 71.5 beats 62.5×4 = 70.8
  });

  test('import keeps each entry own day and time; a bad day falls back to the open one', () async {
    final sent = <Map<String, dynamic>>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('island_link/link'),
      (call) async {
        if (call.method == 'fitAdd') sent.add(jsonDecode(call.arguments as String) as Map<String, dynamic>);
        return false;
      },
    );
    await Fit.importCoach('''```fit
{"log":[{"day":"2026-12-04","time":"20:15","k":"food","name":"bun bo","kcal":550,"prot":28},
        {"day":"yesterday","time":"7:05","k":"weight","val":84.8}]}
```''', today, FitData.parse(store([])));
    expect(sent[0]['day'], '2026-12-04');
    expect(sent[0]['time'], '20:15');
    expect(sent[1]['day'], today);
    expect(sent[1]['time'], '07:05');
  });

  // Same numbers as the PC's `fit` (burn_of / left_range): the two must agree.
  test('burn and kcal-left range match the PC', () {
    expect(burnOf({'k': 'move', 'name': 'vacuum', 'min': 30}, 85), 98);
    expect(burnOf({'k': 'move', 'name': 'moving stuff', 'min': 60}, 85), 408);
    expect(burnOf({'k': 'move', 'name': 'walking around + vacuum', 'min': 30}, 85), 98);
    expect(burnOf({'k': 'gym', 'items': [{'name': 'treadmill', 'min': 20, 'speed': 6, 'incline': 8}]}, 85), 198);
    expect(
      burnOf({'k': 'gym', 'start': '13:00', 'end': '15:00', 'items': [
        {'name': 'bench', 'sets': [{'kg': 60, 'reps': 5}, {'kg': 60, 'reps': 5}, {'kg': 60, 'reps': 5}]},
        {'name': 'treadmill', 'min': 20, 'speed': 6, 'incline': 8},
      ]}, 85),
      552,
    );
    expect(burnOf({'k': 'move', 'name': 'x', 'min': 10, 'burn': 123}, 85), 123);
    expect(leftRange(2200, 1220), (850, 1100));
    expect(leftText(leftRange(2200, 2600)), 'over by ~150–650');
  });

  test('activity from the coach imports with its time, and counts as burned', () async {
    final sent = <Map<String, dynamic>>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('island_link/link'),
      (call) async {
        if (call.method == 'fitAdd') sent.add(jsonDecode(call.arguments as String) as Map<String, dynamic>);
        return false;
      },
    );
    await Fit.importCoach('''```fit
{"log":[{"day":"$today","time":"18:00","k":"move","name":"heavy cleaning","min":60}]}
```''', today, FitData.parse(store([])));
    expect(sent.single, containsPair('k', 'move'));
    expect(sent.single['time'], '18:00');
    expect(sent.single['min'], 60);
    final d = FitData.parse(store([sent.single]));
    expect(d.burned(today), 255); // (4.0 - 1) × 85 kg × 1 h
  });
}
