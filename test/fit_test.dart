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
    expect(done, '1 logged · 1 filled in · 1 food saved · plan needs your PC connected');
    expect(sent.firstWhere((e) => e['k'] == 'food' && e['name'] == 'pho-bo')['time'], '09:05');
    expect(sent.firstWhere((e) => e['id'] == 'w1')['est'], false);
    expect(sent.firstWhere((e) => e['k'] == 'preset')['tags'], ['fried']);
    expect(await Fit.importCoach('no block here', today, d), isNull);
  });
}
