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

String _num(Object? v) => v is num && v == v.roundToDouble() ? '${v.round()}' : '${v ?? 0}';

/// "60×5×3 62.5×4": equal sets in a row are counted.
String setsText(List sets) {
  final runs = <(String, int)>[];
  for (final st in sets.cast<Map<String, dynamic>>()) {
    final key = '${_num(st['kg'])}×${st['reps']}';
    if (runs.isNotEmpty && runs.last.$1 == key) {
      runs[runs.length - 1] = (key, runs.last.$2 + 1);
    } else {
      runs.add((key, 1));
    }
  }
  return runs.map((r) => r.$2 > 1 ? '${r.$1}×${r.$2}' : r.$1).join(' ');
}

String itemText(Map<String, dynamic> it) {
  if ((it['sets'] as List?)?.isNotEmpty ?? false) return '${it['name']} ${setsText(it['sets'] as List)}';
  final extra = [
    if (it['km'] != null) '${_num(it['km'])} km',
    if (it['speed'] != null) '${_num(it['speed'])} km/h',
    if (it['incline'] != null) '${_num(it['incline'])}% incline',
  ];
  return '${it['name']} ${_num(it['min'])} min${extra.isEmpty ? '' : ' (${extra.join(', ')})'}';
}

/// Burned kcal: EXTRA over resting = (MET − 1) × kg × hours (the food target already covers resting and normal life).
/// METs from the Compendium of Physical Activities; the first keyword match wins. Same table + maths as the PC's
/// `fit` (METS / burn_of): keep them alike.
const _mets = <(List<String>, double)>[
  (['moving', 'furniture', 'carry', 'box'], 5.8),
  (['heavy clean', 'scrub'], 4.0),
  (['vacuum', 'mop', 'sweep', 'clean'], 3.3),
  (['jump rope'], 11.0),
  (['stairs'], 8.8),
  (['run', 'jog'], 8.3),
  (['football', 'soccer'], 7.0),
  (['row'], 7.0),
  (['bike', 'cycl'], 6.8),
  (['basketball'], 6.5),
  (['swim'], 6.0),
  (['hike'], 6.0),
  (['badminton'], 5.5),
  (['dance'], 5.0),
  (['elliptical'], 5.0),
  (['brisk'], 4.3),
  (['walk', 'treadmill'], 3.5),
  (['yoga'], 2.5),
  (['stretch'], 2.3),
];
const _liftMet = 3.5, _otherMet = 3.5;

double metFor(String name, [num? speed, num? incline]) {
  if (speed != null && speed > 0) {
    // treadmill / walk / run with a speed: ACSM equations (m/min, grade)
    final v = speed * 1000 / 60, g = (incline ?? 0) / 100;
    return (3.5 + (speed < 8 ? 0.1 * v + 1.8 * v * g : 0.2 * v + 0.9 * v * g)) / 3.5;
  }
  final n = name.toLowerCase();
  for (final (keys, met) in _mets) {
    if (keys.any(n.contains)) return met;
  }
  return _otherMet;
}

int _span(String a, String b) {
  int m(String t) => int.parse(t.split(':')[0]) * 60 + int.parse(t.split(':')[1]);
  return (m(b) - m(a)) % (24 * 60);
}

/// Extra kcal one activity ("move") or gym session burned; a "burn" the coach set wins.
int burnOf(Entry e, num kg) {
  if (e['burn'] != null) return _n(e['burn']).round();
  double kcal(double met, num minutes) => max(met - 1, 0) * kg * minutes / 60;
  switch (e['k']) {
    case 'move':
      return kcal(metFor('${e['name']}'), _n(e['min'])).round();
    case 'gym':
      final items = (e['items'] as List? ?? const []).cast<Map<String, dynamic>>();
      final cardio = items.where((i) => _n(i['min']) > 0).toList();
      final sets = items.fold<int>(0, (a, i) => a + ((i['sets'] as List?)?.length ?? 0));
      final cardioMin = cardio.fold<num>(0, (a, i) => a + _n(i['min']));
      final span = e['start'] != null && e['end'] != null ? _span('${e['start']}', '${e['end']}') : sets * 2.5;
      final liftMin = sets > 0 ? max(span - cardioMin, 0) : 0;
      return (cardio.fold<double>(
                0,
                (a, i) => a + kcal(metFor('${i['name']}', i['speed'] as num?, i['incline'] as num?), _n(i['min'])),
              ) +
              kcal(_liftMet, liftMin))
          .round();
    default:
      return 0;
  }
}

/// kcal left as a range: food numbers are estimates (±10 %, at least ±100), rounded to 50. Same rule as `fit`.
(int, int) leftRange(num target, num eaten) {
  final left = target - eaten, spread = max(100, 0.1 * eaten);
  int r(num x) => (x / 50).round() * 50;
  return (r(left - spread), r(left + spread));
}

/// "about 850–1100 left" / "over by about 100–350".
String leftText((int, int) r) => r.$2 < 0 ? 'over by ~${-r.$2}–${-r.$1}' : '~${max(r.$1, 0)}–${r.$2}';

String moveText(Entry e) => '${e['name']} ${_num(_n(e['min']))} min';

/// One line for a session, same as the PC's `fit`: "13:00–14:10 bench 60×5×3 · treadmill 20 min · felt strong".
String gymText(Entry e) {
  final span = e['start'] != null && e['end'] != null
      ? '${e['start']}–${e['end']} '
      : e['start'] != null
      ? 'from ${e['start']} '
      : '';
  final parts = [
    ...(e['items'] as List? ?? const []).cast<Map<String, dynamic>>().map(itemText),
    if ((e['note'] as String? ?? '').isNotEmpty) e['note'] as String,
  ];
  return '$span${parts.join(' · ')}'.trim();
}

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

  /// Your weight on [day] (last weigh-in up to then), for burn estimates.
  num kgOn(String day) {
    final w = weights.entries.where((e) => e.key.compareTo(day) <= 0).toList()..sort((a, b) => a.key.compareTo(b.key));
    return w.isEmpty ? _n(plan['startKg'] ?? 85) : w.last.value;
  }

  /// Extra kcal burned on [day] by workouts and activities (info only: the target doesn't grow).
  int burned(String day) {
    final kg = kgOn(day);
    return [...on(day, 'gym'), ...on(day, 'move')].fold(0, (a, e) => a + burnOf(e, kg));
  }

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

  /// Foods logged by name only (last 7 days): the coach fills their kcal in.
  List<Entry> get waiting {
    final since = isoDay(DateTime.now().subtract(const Duration(days: 6)));
    return entries.values
        .where((e) => e['k'] == 'food' && e['est'] == true && (e['day'] as String).compareTo(since) >= 0)
        .toList()
      ..sort((a, b) => '${a['day']}${a['time']}'.compareTo('${b['day']}${b['time']}'));
  }

  // ── gym sessions: {"k":"gym","start","end","items":[{"name","sets":[{"kg","reps"}]} | {"name","min","km","speed","incline"}],"note"} ──

  /// Today's open session (started, not finished).
  Entry? openSession(String day) {
    final open = on(day, 'gym').where((e) => e['start'] != null && e['end'] == null).toList();
    return open.isEmpty ? null : open.last;
  }

  /// What you did on [name] the last time before [before] (a session id), for "last time: 60×5×3".
  Map<String, dynamic>? lastTime(String name, String before) {
    final sessions = entries.values.where((e) => e['k'] == 'gym' && e['id'] != before).toList()
      ..sort((a, b) => '${b['day']}${b['time']}'.compareTo('${a['day']}${a['time']}'));
    for (final s in sessions) {
      for (final it in (s['items'] as List? ?? const []).cast<Map<String, dynamic>>()) {
        if (it['name'] == name) return {...it, 'day': s['day']};
      }
    }
    return null;
  }

  /// Exercise → its best set ever (by estimated 1-rep max, Epley).
  Map<String, ({num kg, num reps, double e1rm})> get bestLifts {
    final best = <String, ({num kg, num reps, double e1rm})>{};
    for (final s in entries.values.where((e) => e['k'] == 'gym')) {
      for (final it in (s['items'] as List? ?? const []).cast<Map<String, dynamic>>()) {
        for (final st in (it['sets'] as List? ?? const []).cast<Map<String, dynamic>>()) {
          final kg = _n(st['kg']), reps = _n(st['reps']), r = kg * (1 + reps / 30);
          if (r > (best[it['name']]?.e1rm ?? 0)) best[it['name'] as String] = (kg: kg, reps: reps, e1rm: r.toDouble());
        }
      }
    }
    return best;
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
  static Future<void> add(String kind, String day, Map<String, Object?> fields, {String? time}) {
    final now = DateTime.now();
    time ??= day == isoDay(now) ? '${_pad2(now.hour)}:${_pad2(now.minute)}' : '12:00';
    return _put({'id': _id(), 'mod': now.millisecondsSinceEpoch, 'day': day, 'time': time, 'k': kind, ...fields});
  }

  static Future<void> eat(Entry preset, String day) =>
      add('food', day, {'name': preset['name'], 'kcal': preset['kcal'], 'prot': preset['prot']});

  /// A food by name only: 0 kcal until the coach fills it in ("est").
  static Future<void> logName(String name, String day) =>
      add('food', day, {'name': _food(name), 'kcal': 0, 'prot': 0, 'est': true});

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

  /// An edit is the same id again with a newer mod: it wins on both devices.
  static Future<void> update(Entry e, Map<String, Object?> changes) =>
      _put({...e, ...changes, 'mod': DateTime.now().millisecondsSinceEpoch});

  static Future<void> remove(Entry e) => update(e, {'del': true});

  /// Water −: takes back the day's last water entry.
  static Future<void> waterBack(FitData d, String day) async {
    final w = d.on(day, 'water')..sort((a, b) => _n(a['mod']).compareTo(_n(b['mod'])));
    if (w.isNotEmpty) await remove(w.last);
  }

  // ── coach chat in the Claude app ──

  /// The coach's rules: who I am and the exact block to end replies with. Every entry carries its day and time, so a
  /// meal told later still lands where it belongs. Used by Ask coach and, saved once, by a Claude Project.
  static String rules(Map<String, dynamic> p) =>
      """You are my diet + gym coach (male, 181 cm, gamer; goal ${p['goalKg']} kg, abs, strong bench). Plain English, short.
Targets: ${p['kcal']} kcal, ${p['protein']} g protein, ${p['waterMl']} ml water a day; eating after ${p['lateHour']}:00 counts as late.
When I tell you what I ate, drank, weighed or trained, answer in 1-2 lines (what's left today + one food idea) and END with
a code block for my tracker app, exactly this shape (only the keys you need; Vietnamese-portion estimates).
EVERY log entry has "day" (YYYY-MM-DD) and "time" (HH:MM): use what I say ("yesterday 8pm"), else the time of my message.
```fit
{"log":[{"day":"2026-12-05","time":"12:30","k":"food","name":"pho-bo","kcal":450,"prot":30},
        {"day":"2026-12-05","time":"07:10","k":"weight","val":84.6},
        {"day":"2026-12-05","time":"15:00","k":"water","val":250},
        {"day":"2026-12-05","time":"18:00","k":"move","name":"heavy cleaning","min":60},
        {"day":"2026-12-05","time":"18:00","k":"gym","start":"18:00","end":"19:10","items":[{"name":"bench press","sets":[{"kg":60,"reps":5},{"kg":60,"reps":5}]},{"name":"treadmill","min":20,"speed":6,"incline":8}],"note":"felt strong"}],
 "foods":[{"name":"pho-bo","kcal":450,"prot":30,"tags":[]}],
 "plan":{"kcal":2100,"note":"one-line note for me"}}
```
"foods" saves new foods so I can tap them next time (tags: sugar, snack, fried, drink, instant). "fix" fills in foods I
logged by name only: {"fix":[{"id":"<id>","kcal":650,"prot":35}]}.
"plan" changes targets. Lasting ones at the top level: no drop in the 7-day weight for 2 weeks = kcal -150, losing over
1 kg a week = kcal +150, and say why in "note". A plan for certain days goes in "days" (only those dates change):
"plan":{"days":{"2026-12-06":{"kcal":1900,"protein":170,"note":"after the cheat day: walk 30 min, no snacks"}}}
(keys: kcal, protein, waterMl, steps, note; null removes a day's plan). After a cheat day: never starve, at most
-300 kcal for 1-2 days, high protein, water, a walk.
"move" = activity outside the gym (walk, cleaning, moving stuff, sport): name + minutes; the app estimates kcal burned
from my weight (add "burn" only if you know better; gym entries can carry "burn" too). When I say I WILL do something
("cleaning at 6pm"), log it now at that time and tell me to delete it if I skip it. Burned kcal is info: don't raise
my food target for it (it already counts normal activity); only after a very big day (600+) suggest +200 kcal of
protein food. kcal left is a range (food numbers are estimates): talk in ranges ("about 850-1100 left").""";

  /// One day in full for the coach: totals vs that day's plan, every food, the workout, water and weight.
  static String dayDetail(FitData d, String iso) {
    final x = d.totals(iso), p = d.planFor(iso), kg = d.weights[iso];
    final name = const ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'][DateTime.parse(iso).weekday - 1];
    return [
      '$iso ($name): ${x.kcal.round()} / ${p['kcal']} kcal, ${x.prot.round()} / ${p['protein']} g protein, '
          '${x.water.round()} ml water${kg != null ? ', $kg kg' : ''}',
      for (final e in d.on(iso, 'food'))
        '  - ${e['time']} ${e['name']} ${e['est'] == true ? '? kcal' : '${_n(e['kcal']).round()} kcal ${_n(e['prot']).round()} g'}',
      for (final e in d.on(iso, 'gym')) '  - gym: ${gymText(e)} (~${burnOf(e, d.kgOn(iso))} kcal burned)',
      for (final e in d.on(iso, 'move')) '  - ${e['time']} ${moveText(e)} (~${burnOf(e, d.kgOn(iso))} kcal burned)',
      if ((d.plan['days'] as Map?)?[iso] case final Map<String, dynamic> dp) '  - plan for this day: ${jsonEncode(dp)}',
    ].join('\n');
  }

  /// The first message of a phone coach chat: rules + a fixed-size brief (never the whole history), like `fit brief`.
  /// [days] = days you picked to look at in full (at most 14); [ask] = what you want (check-in when empty).
  static String brief(FitData d, {List<String> days = const [], String ask = ''}) {
    final now = DateTime.now(), today = isoDay(now), p = d.planFor(today), t = d.totals(today), h = d.habits(now);
    String line(String iso) {
      final x = d.totals(iso);
      final kg = d.weights[iso];
      return '$iso: ${x.kcal.round()} kcal, ${x.prot.round()} g protein, ${x.water.round()} ml'
          '${kg != null ? ', $kg kg' : ''}${d.on(iso, 'gym').isNotEmpty ? ', gym' : ''}'
          '${d.burned(iso) > 0 ? ', burned ~${d.burned(iso)}' : ''}';
    }

    final note = p['note'] as String? ?? '';
    final change = h.weekChange != null ? ', ${h.weekChange!.toStringAsFixed(1)} kg vs last week' : '';
    return """${rules(p)}

Plan: ${p['kcal']} kcal, ${p['protein']} g protein, ${p['waterMl']} ml water, ${p['steps']} steps, late eating after ${p['lateHour']}:00.${note.isEmpty ? '' : '\nCurrent note: $note'}
${d.waiting.isEmpty ? '' : 'FIRST estimate these foods I logged by name only (put them in "fix"):\n${d.waiting.map((e) => '- id ${e['id']}: ${e['day']} ${e['time']} ${e['name']}').join('\n')}\n'}Today so far: ${t.kcal.round()} kcal (left ${leftText(leftRange(p['kcal'] as num, t.kcal))}), ${t.prot.round()} g protein, ${t.water.round()} ml water${d.burned(today) > 0 ? ', ~${d.burned(today)} kcal burned moving' : ''}.
${d.on(today, 'food').map((e) => '- ${e['time']} ${e['name']} ${e['est'] == true ? '? kcal' : '${_n(e['kcal']).round()} kcal ${_n(e['prot']).round()} g'}').join('\n')}
Saved foods: ${d.presetsByUse.take(20).map((e) => e['name']).join(', ')}

Last 7 days:
${[for (var i = 6; i >= 0; i--) isoDay(now.subtract(Duration(days: i)))].where((iso) => iso.compareTo('${p['startDay'] ?? ''}') >= 0).map(line).join('\n')}
Habits: streak ${h.streak}, on kcal ${h.onKcal}/${h.logged}, protein ${h.onProt}/${h.logged}, sugary ${h.sugar}, snacks ${h.snack}, late ${h.late}, gym ${h.gym}x$change.
Best sets: ${(d.bestLifts.entries.toList()..sort((a, b) => b.value.e1rm.compareTo(a.value.e1rm))).take(5).map((b) => '${b.key} ${_num(b.value.kg)}×${b.value.reps} (e1RM ${b.value.e1rm.round()} kg)').join(', ')}

${days.isEmpty ? '' : '\nThe days I picked, in full:\n${(days.toList()..sort()).take(14).map((iso) => dayDetail(d, iso)).join('\n')}\n'}
${ask.isEmpty ? 'Say hi in one line and tell me the one thing to focus on today.' : ask}""";
  }

  /// Saves a plan.json change (Plan screen, coach Import): shown at once, queued for the PC like log entries.
  /// True when the PC is connected right now (otherwise it goes on the next connect).
  static Future<bool> savePlan(Map<String, Object?> patch) async =>
      await _methods.invokeMethod<bool>('fitPlan', jsonEncode(patch)) ?? false;

  /// Opens a new chat in the Claude app with [text] (falls back to Android's share sheet).
  static Future<void> askClaude(String text) => _methods.invokeMethod('askClaude', text);

  static const _kinds = {'food', 'weight', 'water', 'steps', 'waist', 'gym', 'move'};
  static String _food(Object? name) => '${name ?? ''}'.trim().toLowerCase().replaceAll(RegExp(r'[\s,]+'), '-');

  /// Imports the ```fit``` block the coach wrote (pasted by you into the Import box). Returns a summary, or null if none found.
  static Future<String?> importCoach(String text, String day, FitData d) async {
    final m = RegExp(r'```fit\s*([\s\S]*?)```').firstMatch(text) ?? RegExp(r'(\{[\s\S]*\})').firstMatch(text);
    final Object? j;
    try {
      j = m == null ? null : jsonDecode(m.group(1)!);
    } on FormatException {
      return null;
    }
    if (j is! Map<String, dynamic>) return null;
    var foods = 0, logs = 0;
    for (final f in (j['foods'] as List? ?? const []).whereType<Map<String, dynamic>>()) {
      final name = _food(f['name']);
      if (name.isEmpty) continue;
      await _put({
        'id': 'p:$name',
        'mod': DateTime.now().millisecondsSinceEpoch,
        'k': 'preset',
        'name': name,
        'kcal': _n(f['kcal']),
        'prot': _n(f['prot']),
        'tags': (f['tags'] as List? ?? const []).whereType<String>().toList(),
      });
      foods++;
    }
    for (final e in (j['log'] as List? ?? const []).whereType<Map<String, dynamic>>()) {
      final kind = e['k'] as String? ?? '';
      if (!_kinds.contains(kind)) continue;
      final fields = <String, Object?>{
        ...switch (kind) {
          'food' => {'name': _food(e['name']), 'kcal': _n(e['kcal']), 'prot': _n(e['prot'])},
          'gym' => {
            for (final k in ['start', 'end', 'items']) k: ?e[k],
          },
          'move' => {'name': '${e['name'] ?? 'activity'}', 'min': _n(e['min'])},
          _ => {'val': _n(e['val'])},
        },
        if (e['note'] != null) 'note': '${e['note']}',
        if (e['burn'] != null && (kind == 'gym' || kind == 'move')) 'burn': _n(e['burn']),
      };
      final time = e['time'] as String?;
      final okTime = time != null && RegExp(r'^\d{1,2}:\d{2}$').hasMatch(time);
      await add(
        kind,
        RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch('${e['day']}') ? e['day'] as String : day,
        fields,
        time: okTime ? time.padLeft(5, '0') : null,
      );
      logs++;
    }
    var fixed = 0;
    for (final f in (j['fix'] as List? ?? const []).whereType<Map<String, dynamic>>()) {
      final e = d.entries[f['id']];
      if (e == null || f['kcal'] == null) continue;
      await update(e, {'kcal': _n(f['kcal']), 'prot': _n(f['prot']), 'est': false});
      fixed++;
    }
    final plan = j['plan'];
    final hasPlan = plan is Map<String, dynamic> && plan.isNotEmpty;
    final planSent = hasPlan && await savePlan(plan);
    return [
      if (logs > 0) '$logs logged',
      if (fixed > 0) '$fixed filled in',
      if (foods > 0) '$foods food${foods == 1 ? '' : 's'} saved',
      if (hasPlan) planSent ? 'plan updated' : 'plan saved, syncs when your PC connects',
    ].join(' · ');
  }
}
