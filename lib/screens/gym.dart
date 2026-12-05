import 'dart:async';

import 'package:flutter/material.dart';

import '../fit.dart';
import '../link.dart';
import '../theme.dart';
import '../widgets/page.dart';

/// A workout: Start → add exercises (sets of kg × reps with − / + steppers, or cardio minutes / km / speed / incline)
/// → Finish. Every change saves the whole session (same id, newer mod), so it syncs like everything else.
/// Each lift shows what you did last time, and your best set.
class GymScreen extends StatefulWidget {
  const GymScreen({super.key, required this.day});
  final String day;

  @override
  State<GymScreen> createState() => _GymScreenState();
}

class _GymScreenState extends State<GymScreen> {
  FitData? _d;
  late final StreamSubscription<Map<String, dynamic>> _sub;
  late final Timer _tick; // the "34 min" clock

  static const lifts = [
    'bench press',
    'squat',
    'deadlift',
    'overhead press',
    'barbell row',
    'lat pulldown',
    'pull-up',
    'incline db press',
    'romanian deadlift',
    'leg press',
    'leg curl',
    'bulgarian split squat',
    'bicep curl',
    'tricep pushdown',
    'lateral raise',
    'cable crunch',
    'hanging leg raise',
    'plank',
  ];
  static const cardio = ['treadmill', 'walk', 'run', 'bike', 'elliptical', 'jump rope', 'stairs'];

  @override
  void initState() {
    super.initState();
    _load();
    _sub = Link.on('fit').listen((_) => _load());
    _tick = Timer.periodic(const Duration(seconds: 30), (_) => setState(() {}));
  }

  @override
  void dispose() {
    _sub.cancel();
    _tick.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    final d = await Fit.read();
    if (mounted) setState(() => _d = d);
  }

  Entry? get _open => _d?.openSession(widget.day);

  static String _now() {
    final t = TimeOfDay.now();
    return '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';
  }

  Future<void> _save(Entry s, Map<String, Object?> changes) async {
    await Fit.update(s, changes);
    await _load();
  }

  List<Map<String, dynamic>> _items(Entry s) => [
    for (final it in (s['items'] as List? ?? const [])) Map<String, dynamic>.from(it as Map),
  ];

  Future<void> _start() async {
    await Fit.add('gym', widget.day, {'start': _now(), 'items': <Object>[]}, time: _now());
    await _load();
  }

  Future<void> _addExercise(Entry s) async {
    final used = {
      for (final e in _d!.entries.values.where((e) => e['k'] == 'gym'))
        ...(e['items'] as List? ?? const []).map((i) => i['name'] as String),
    };
    final name = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: Cozy.paper,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(28))),
      builder: (ctx) => _ExercisePicker(names: {...used, ...lifts, ...cardio}.toList(), cardio: cardio.toSet()),
    );
    if (name == null || name.trim().isEmpty) return;
    final items = _items(s);
    if (items.any((i) => i['name'] == name)) return;
    final isCardio = cardio.contains(name) || (_d!.lastTime(name, s['id'] as String)?['min'] != null);
    await _save(s, {
      'items': [
        ...items,
        isCardio ? {'name': name, 'min': 0} : {'name': name, 'sets': <Object>[]},
      ],
    });
  }

  Future<void> _setItem(Entry s, int i, Map<String, dynamic>? it) async {
    final items = _items(s);
    it == null ? items.removeAt(i) : items[i] = it;
    await _save(s, {'items': items});
  }

  @override
  Widget build(BuildContext context) {
    final d = _d, s = _open;
    final done = d?.on(widget.day, 'gym').where((e) => e['id'] != s?['id']).toList() ?? const [];
    return CozyPage(
      title: 'Workout',
      resize: true,
      child: d == null
          ? const Center(child: CircularProgressIndicator(color: Cozy.leaf))
          : ListView(
              padding: EdgeInsets.zero,
              children: [
                if (s == null)
                  BubbleButton(
                    label: 'Start workout',
                    icon: Icons.play_arrow_rounded,
                    color: Cozy.leafLight,
                    ledge: Cozy.leaf,
                    onPressed: _start,
                  )
                else ...[
                  _SessionHead(s: s, onFinish: () => _save(s, {'end': _now()}), onNote: (n) => _save(s, {'note': n})),
                  const SizedBox(height: 12),
                  for (final (i, it) in _items(s).indexed) ...[
                    _ItemCard(
                      item: it,
                      last: d.lastTime(it['name'] as String, s['id'] as String),
                      best: d.bestLifts[it['name']],
                      onChange: (v) => _setItem(s, i, v),
                    ),
                    const SizedBox(height: 10),
                  ],
                  BubbleButton(
                    label: 'Add exercise',
                    icon: Icons.add_rounded,
                    height: 54,
                    onPressed: () => _addExercise(s),
                  ),
                ],
                if (done.isNotEmpty) ...[
                  const SizedBox(height: 18),
                  Text('Done today', style: Theme.of(context).textTheme.titleMedium),
                  const SizedBox(height: 6),
                  for (final e in done)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: CozyCard(
                        padding: const EdgeInsets.all(14),
                        child: Text(gymText(e), style: Theme.of(context).textTheme.bodyMedium),
                      ),
                    ),
                ],
                const SizedBox(height: 12),
              ],
            ),
    );
  }
}

class _SessionHead extends StatelessWidget {
  const _SessionHead({required this.s, required this.onFinish, required this.onNote});
  final Entry s;
  final VoidCallback onFinish;
  final void Function(String) onNote;

  @override
  Widget build(BuildContext context) {
    final p = (s['start'] as String).split(':').map(int.parse).toList();
    final now = DateTime.now();
    final mins = now.difference(DateTime(now.year, now.month, now.day, p[0], p[1])).inMinutes;
    return Container(
      padding: const EdgeInsets.fromLTRB(18, 14, 14, 14),
      decoration: BoxDecoration(color: Cozy.night, borderRadius: BorderRadius.circular(24)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  'Started ${s['start']} · ${mins < 0 ? 0 : mins} min',
                  style: Theme.of(context).textTheme.titleMedium?.copyWith(color: Colors.white),
                ),
              ),
              FilledButton.icon(
                style: FilledButton.styleFrom(backgroundColor: Cozy.coral, foregroundColor: Cozy.ink),
                onPressed: onFinish,
                icon: const Icon(Icons.flag_rounded),
                label: const Text('Finish'),
              ),
            ],
          ),
          TextFormField(
            initialValue: s['note'] as String? ?? '',
            style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700),
            decoration: const InputDecoration(
              hintText: 'How did it feel? (note)',
              hintStyle: TextStyle(color: Colors.white54),
              border: InputBorder.none,
            ),
            onFieldSubmitted: onNote,
          ),
        ],
      ),
    );
  }
}

/// One exercise. Lifts: the sets as chips (tap = remove) + kg / reps steppers starting from your last set.
/// Cardio: minutes, km, speed, incline.
class _ItemCard extends StatefulWidget {
  const _ItemCard({required this.item, required this.last, required this.best, required this.onChange});
  final Map<String, dynamic> item;
  final Map<String, dynamic>? last;
  final ({num kg, num reps, double e1rm})? best;
  final void Function(Map<String, dynamic>?) onChange; // null = remove the exercise

  @override
  State<_ItemCard> createState() => _ItemCardState();
}

class _ItemCardState extends State<_ItemCard> {
  late num _kg, _reps;

  List get _sets => widget.item['sets'] as List? ?? const [];

  @override
  void initState() {
    super.initState();
    // start from this session's last set, else last time's first set, else an empty bar
    final from = _sets.isNotEmpty ? _sets.last : (widget.last?['sets'] as List?)?.firstOrNull;
    _kg = (from?['kg'] as num?) ?? 20;
    _reps = (from?['reps'] as num?) ?? 8;
  }

  Widget _stepper(String unit, num value, num step, void Function(num) set) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      IconButton(
        onPressed: () => set((value - step).clamp(0, 999)),
        icon: const Icon(Icons.remove_circle_rounded, color: Cozy.inkSoft),
      ),
      Text(
        '${value is double && value != value.roundToDouble() ? value : value.round()} $unit',
        style: Theme.of(context).textTheme.titleMedium,
      ),
      IconButton(
        onPressed: () => set(value + step),
        icon: const Icon(Icons.add_circle_rounded, color: Cozy.leaf),
      ),
    ],
  );

  @override
  Widget build(BuildContext context) {
    final it = widget.item;
    final isCardio = it['sets'] == null;
    final last = widget.last;
    final t = Theme.of(context).textTheme;
    return CozyCard(
      padding: const EdgeInsets.fromLTRB(16, 10, 8, 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(child: Text(it['name'] as String, style: t.titleMedium)),
              IconButton(
                tooltip: 'Remove',
                onPressed: () => widget.onChange(null),
                icon: const Icon(Icons.close_rounded, color: Cozy.inkSoft),
              ),
            ],
          ),
          if (last != null)
            Text(
              'Last time (${last['day']}): ${itemText(last).substring((it['name'] as String).length).trim()}',
              style: t.bodySmall,
            ),
          if (widget.best != null)
            Text(
              'Best: ${widget.best!.kg}×${widget.best!.reps} · e1RM ${widget.best!.e1rm.round()} kg',
              style: t.bodySmall?.copyWith(color: Cozy.leafDark),
            ),
          const SizedBox(height: 6),
          if (isCardio)
            _CardioFields(item: it, onChange: widget.onChange)
          else ...[
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final (i, st) in _sets.indexed)
                  InputChip(
                    label: Text('${st['kg']}×${st['reps']}'),
                    onDeleted: () => widget.onChange({
                      ...it,
                      'sets': [..._sets]..removeAt(i),
                    }),
                  ),
              ],
            ),
            Row(
              children: [
                _stepper('kg', _kg, 2.5, (v) => setState(() => _kg = v)),
                _stepper('reps', _reps, 1, (v) => setState(() => _reps = v)),
              ],
            ),
            Align(
              alignment: Alignment.centerRight,
              child: FilledButton.icon(
                style: FilledButton.styleFrom(backgroundColor: Cozy.leaf),
                onPressed: () => widget.onChange({
                  ...it,
                  'sets': [
                    ..._sets,
                    {'kg': _kg, 'reps': _reps},
                  ],
                }),
                icon: const Icon(Icons.add_rounded),
                label: Text('Set ${_sets.length + 1}'),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _CardioFields extends StatelessWidget {
  const _CardioFields({required this.item, required this.onChange});
  final Map<String, dynamic> item;
  final void Function(Map<String, dynamic>?) onChange;

  @override
  Widget build(BuildContext context) => Wrap(
    spacing: 10,
    children: [
      for (final (key, label) in [('min', 'min'), ('km', 'km'), ('speed', 'km/h'), ('incline', 'incline %')])
        SizedBox(
          width: 86,
          child: TextFormField(
            initialValue: item[key] == null || item[key] == 0 ? '' : '${item[key]}',
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: InputDecoration(labelText: label),
            onFieldSubmitted: (v) {
              final n = num.tryParse(v.replaceAll(',', '.'));
              onChange({...item, key: ?n}..removeWhere((k, v) => k == key && n == null));
            },
          ),
        ),
    ],
  );
}

/// Pick an exercise: type to filter (what you did before comes first), or use what you typed.
class _ExercisePicker extends StatefulWidget {
  const _ExercisePicker({required this.names, required this.cardio});
  final List<String> names;
  final Set<String> cardio;

  @override
  State<_ExercisePicker> createState() => _ExercisePickerState();
}

class _ExercisePickerState extends State<_ExercisePicker> {
  String _q = '';

  @override
  Widget build(BuildContext context) {
    final q = _q.trim().toLowerCase();
    final hits = widget.names.where((n) => n.contains(q)).toList();
    return Padding(
      padding: EdgeInsets.fromLTRB(20, 18, 20, 12 + MediaQuery.viewInsetsOf(context).bottom),
      child: SizedBox(
        height: MediaQuery.sizeOf(context).height * 0.6,
        child: Column(
          children: [
            TextField(
              autofocus: true,
              decoration: const InputDecoration(prefixIcon: Icon(Icons.search_rounded), hintText: 'Exercise'),
              onChanged: (v) => setState(() => _q = v),
              onSubmitted: (_) => Navigator.pop(context, hits.length == 1 ? hits.first : q),
            ),
            Expanded(
              child: ListView(
                children: [
                  if (q.isNotEmpty && !hits.contains(q))
                    ListTile(
                      leading: const Icon(Icons.add_circle_rounded, color: Cozy.leaf),
                      title: Text('"$q"'),
                      onTap: () => Navigator.pop(context, q),
                    ),
                  for (final n in hits)
                    ListTile(
                      leading: Icon(
                        widget.cardio.contains(n) ? Icons.directions_run_rounded : Icons.fitness_center_rounded,
                        color: Cozy.inkSoft,
                      ),
                      title: Text(n, style: Theme.of(context).textTheme.bodyMedium),
                      onTap: () => Navigator.pop(context, n),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
