// Fitness log on the phone: same data and rules as the PC's `fit` tracker. The native side (FitStore.kt) keeps the
// files and syncs them with the PC; this file reads them and adds entries.
//
// log.jsonl is append-only: one entry per line, the newest "mod" per id wins, "del" hides it. Kinds:
// food {name,kcal,prot} · preset {name,kcal,prot,tags} (id "p:<name>") · weight/water/steps/waist {val} · gym {note}.
// plan.json comes from the PC (the coach chat edits it): daily targets, "days" overrides, a coach "note".
import 'dart:convert';
import 'dart:math';

import 'package:flutter/services.dart';

typedef Entry = Map<String, dynamic>;

String isoDay(DateTime d) => '${d.year}-${_pad2(d.month)}-${_pad2(d.day)}';
String _pad2(int n) => n.toString().padLeft(2, '0');
num _n(Object? v) => v is num ? v : 0;

class DayTotals {
  const DayTotals(this.kcal, this.prot, this.water, this.steps);
  final num kcal, prot, water, steps;
}

class Habits {
  const Habits({
    required this.logged,
    required this.avgKcal,
    required this.onKcal,
    required this.onProt,
    required this.sugar,
    required this.snack,
    required this.late,
    required this.gym,
    required this.streak,
    this.avgKg,
    this.weekChange,
  });
  final int logged, avgKcal, onKcal, onProt, sugar, snack, late, gym, streak;
  final double? avgKg, weekChange;
}

class FitData {
  FitData(this.entries, this.plan, this.pending);
  final Map<String, Entry> entries; // id → newest, deleted ones dropped
  final Map<String, dynamic> plan;
  final int pending; // entries the PC hasn't confirmed yet

  static const _defaults = {
    'goalKg': 70,
    'startKg': 85,
    'kcal': 2200,
    'protein': 160,
    'waterMl': 2500,
    'steps': 8000,
    'lateHour': 21,
  };

  factory FitData.parse(String raw) {
    final j = jsonDecode(raw) as Map<String, dynamic>;
    final newest = <String, Entry>{};
    for (final line in (j['log'] as String).split('\n')) {
      if (line.trim().isEmpty) continue;
      try {
        final e = jsonDecode(line) as Entry;
        final id = e['id'] as String?;
        if (id != null && _n(e['mod']) >= _n(newest[id]?['mod'] ?? -1)) newest[id] = e;
      } on FormatException {
        continue;
      }
    }
    newest.removeWhere((_, e) => e['del'] == true);
    final plan = jsonDecode(j['plan'] as String? ?? 'null') as Map<String, dynamic>?;
    return FitData(newest, {..._defaults, ...?plan}, j['pending'] as int? ?? 0);
  }

  /// Targets for one day: the plan's defaults with that day's overrides.
  Map<String, dynamic> planFor(String day) => {
    ...plan,
    ...?(plan['days'] as Map<String, dynamic>?)?[day] as Map<String, dynamic>?,
  };

  List<Entry> on(String day, [String? kind]) =>
      entries.values.where((e) => e['day'] == day && (kind == null || e['k'] == kind)).toList()
        ..sort((a, b) => '${a['time']}${a['mod']}'.compareTo('${b['time']}${b['mod']}'));

  DayTotals totals(String day) {
    final food = on(day, 'food');
    final steps = on(day, 'steps');
    return DayTotals(
      food.fold<num>(0, (a, e) => a + _n(e['kcal'])),
      food.fold<num>(0, (a, e) => a + _n(e['prot'])),
      on(day, 'water').fold<num>(0, (a, e) => a + _n(e['val'])),
      steps.isEmpty ? 0 : _n(steps.last['val']),
    );
  }

  Map<String, Entry> get presets => {
    for (final e in entries.values.where((e) => e['k'] == 'preset')) e['name'] as String: e,
  };

  /// Saved foods, the ones you log most first.
  List<Entry> get presetsByUse {
    final used = <String, int>{};
    for (final e in entries.values.where((e) => e['k'] == 'food')) {
      used.update(e['name'] as String, (n) => n + 1, ifAbsent: () => 1);
    }
    int uses(Entry e) => used[e['name']] ?? 0;
    return presets.values.toList()..sort((a, b) {
      final byUse = uses(b).compareTo(uses(a));
      return byUse != 0 ? byUse : (a['name'] as String).compareTo(b['name'] as String);
    });
  }

  /// day → kg, the last weigh-in of each day.
  Map<String, double> get weights {
    final w = entries.values.where((e) => e['k'] == 'weight').toList()
      ..sort((a, b) => _n(a['mod']).compareTo(_n(b['mod'])));
    return {for (final e in w) e['day'] as String: _n(e['val']).toDouble()};
  }

  double? avgKg(DateTime end, [int days = 7]) {
    final w = weights;
    final xs = [for (var i = 0; i < days; i++) w[isoDay(end.subtract(Duration(days: i)))]].whereType<double>();
    return xs.isEmpty ? null : xs.reduce((a, b) => a + b) / xs.length;
  }

  /// The last 7 days: same numbers the PC's `fit brief` gives the coach.
  Habits habits(DateTime end) {
    final days = [for (var i = 0; i < 7; i++) isoDay(end.subtract(Duration(days: i)))];
    final logged = days.where((d) => on(d, 'food').isNotEmpty).toList();
    final foods = [for (final d in days) ...on(d, 'food')];
    int tagged(String t) => foods.where((e) => ((presets[e['name']]?['tags'] as List?) ?? const []).contains(t)).length;
    var streak = 0;
    for (var i = 0; i < 400; i++) {
      if (on(isoDay(end.subtract(Duration(days: i))), 'food').isEmpty) {
        if (i == 0) continue; // today not logged yet doesn't break it
        break;
      }
      streak++;
    }
    final a = avgKg(end), b = avgKg(end.subtract(const Duration(days: 7)));
    return Habits(
      logged: logged.length,
      avgKcal: logged.isEmpty ? 0 : (logged.map((d) => totals(d).kcal).reduce((x, y) => x + y) / logged.length).round(),
      onKcal: logged.where((d) => totals(d).kcal <= _n(planFor(d)['kcal']) + 100).length,
      onProt: logged.where((d) => totals(d).prot >= _n(planFor(d)['protein']) * 0.9).length,
      sugar: tagged('sugar'),
      snack: tagged('snack'),
      late: foods
          .where((e) => int.parse((e['time'] as String? ?? '0:0').split(':').first) >= _n(plan['lateHour']))
          .length,
      gym: days.where((d) => on(d, 'gym').isNotEmpty).length,
      streak: streak,
      avgKg: a,
      weekChange: a != null && b != null ? a - b : null,
    );
  }
}

abstract final class Fit {
  static const _methods = MethodChannel('island_link/link');
  static final _rnd = Random();

  static Future<FitData> read() async => FitData.parse((await _methods.invokeMethod<String>('fitRead'))!);

  static Future<void> _put(Entry e) => _methods.invokeMethod('fitAdd', jsonEncode(e));

  static String _id() =>
      'ph${DateTime.now().millisecondsSinceEpoch.toRadixString(16)}${_rnd.nextInt(1 << 16).toRadixString(16)}';

  /// A new entry on [day] (today = the time now; a past day = noon, so it never counts as late eating).
  static Future<void> add(String kind, String day, Map<String, Object?> fields) {
    final now = DateTime.now();
    final time = day == isoDay(now) ? '${_pad2(now.hour)}:${_pad2(now.minute)}' : '12:00';
    return _put({'id': _id(), 'mod': now.millisecondsSinceEpoch, 'day': day, 'time': time, 'k': kind, ...fields});
  }

  static Future<void> eat(Entry preset, String day) =>
      add('food', day, {'name': preset['name'], 'kcal': preset['kcal'], 'prot': preset['prot']});

  /// Saves (or fixes) a food, then logs it.
  static Future<void> newFood(String name, num kcal, num prot, String day, {List<String> tags = const []}) async {
    name = name.trim().toLowerCase().replaceAll(RegExp(r'[\s,]+'), '-');
    final preset = {
      'id': 'p:$name',
      'mod': DateTime.now().millisecondsSinceEpoch,
      'k': 'preset',
      'name': name,
      'kcal': kcal,
      'prot': prot,
      'tags': tags,
    };
    await _put(preset);
    await eat(preset, day);
  }

  static Future<void> remove(Entry e) => _put({...e, 'mod': DateTime.now().millisecondsSinceEpoch, 'del': true});
}
