import 'dart:convert';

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
}
