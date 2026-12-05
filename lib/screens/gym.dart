import 'package:flutter/material.dart';

import '../fit.dart';
import '../theme.dart';
import '../widgets/page.dart';

/// Log a workout after it's done, in one go: when (start → end), what (lifts as kg × reps rows, cardio as
/// minutes / km / speed / incline), a note, then Save. Nothing is written until Save. Tap a gym row later to edit it.
class GymScreen extends StatefulWidget {
  const GymScreen({super.key, required this.day, required this.data, this.entry});
  final String day;
  final FitData data;
  final Entry? entry; // editing an old workout

  @override
  State<GymScreen> createState() => _GymScreenState();
}

class _GymScreenState extends State<GymScreen> {
  static const lifts = [
    'bench press',
    'incline chest press machine',
    'chest press machine',
    'pec deck fly',
    'cable lateral raise',
    'cable fly',
    'one-arm cable tricep pushdown',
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

  late TimeOfDay _start, _end;
  late List<Map<String, dynamic>> _items;
  late String _note;

  @override
  void initState() {
    super.initState();
    final e = widget.entry;
    final now = TimeOfDay.now();
    _end = _parse(e?['end']) ?? now;
    _start = _parse(e?['start']) ?? TimeOfDay(hour: (now.hour - 1) % 24, minute: now.minute);
    _items = [
      for (final it in (e?['items'] as List? ?? const []))
        {
          ...Map<String, dynamic>.from(it as Map),
          if (it['sets'] != null) 'sets': [for (final s in it['sets'] as List) Map<String, dynamic>.from(s as Map)],
        },
    ];
    _note = e?['note'] as String? ?? '';
  }

  static TimeOfDay? _parse(Object? s) {
    final p = '${s ?? ''}'.split(':');
    return p.length == 2 && int.tryParse(p[0]) != null
        ? TimeOfDay(hour: int.parse(p[0]), minute: int.parse(p[1]))
        : null;
  }

  static String _hm(TimeOfDay t) => '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';

  Future<void> _pickTime(bool start) async {
    final t = await showTimePicker(context: context, initialTime: start ? _start : _end);
    if (t != null) setState(() => start ? _start = t : _end = t);
  }

  Future<void> _addExercise() async {
    final used = {
      for (final e in widget.data.entries.values.where((e) => e['k'] == 'gym'))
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
    final last = widget.data.lastTime(name, widget.entry?['id'] as String? ?? '');
    final isCardio = cardio.contains(name) || last?['min'] != null;
    setState(
      () => _items.add(
        isCardio
            ? {'name': name}
            : {
                'name': name,
                'sets': [_blankSet()],
              },
      ),
    );
  }

  Future<void> _save() async {
    final items = [
      for (final it in _items)
        if (it['sets'] == null)
          {for (final MapEntry(:key, :value) in it.entries) key: ?value}
        else
          {
            ...it,
            'sets': [
              for (final s in it['sets'] as List)
                if (s['kg'] != null && s['reps'] != null) s,
            ],
          },
    ].where((it) => it['sets'] == null ? it['min'] != null : (it['sets'] as List).isNotEmpty).toList();
    final fields = {'start': _hm(_start), 'end': _hm(_end), 'items': items, 'note': _note.trim()};
    final e = widget.entry;
    await (e == null
        ? Fit.add('gym', widget.day, fields, time: _hm(_start))
        : Fit.update(e, {...fields, 'time': _hm(_start)}));
    if (mounted) Navigator.pop(context);
  }

  Future<void> _delete() async {
    await Fit.remove(widget.entry!);
    if (mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    var mins = (_end.hour * 60 + _end.minute) - (_start.hour * 60 + _start.minute);
    if (mins < 0) mins += 24 * 60;
    return CozyPage(
      title: widget.entry == null ? 'Log workout' : 'Edit workout',
      resize: true,
      child: ListView(
        padding: EdgeInsets.zero,
        children: [
          CozyCard(
            padding: const EdgeInsets.all(14),
            child: Row(
              children: [
                Expanded(
                  child: _TimeButton(label: 'Start', time: _hm(_start), onTap: () => _pickTime(true)),
                ),
                const Padding(
                  padding: EdgeInsets.symmetric(horizontal: 8),
                  child: Icon(Icons.arrow_forward_rounded, color: Cozy.inkSoft),
                ),
                Expanded(
                  child: _TimeButton(label: 'End', time: _hm(_end), onTap: () => _pickTime(false)),
                ),
                const SizedBox(width: 10),
                Column(
                  children: [
                    Text('$mins min', style: t.titleMedium?.copyWith(color: Cozy.leafDark)),
                    // live estimate from what's filled in so far (burnOf: same maths as the PC)
                    Text(
                      '🔥 ~${burnOf({'k': 'gym', 'start': _hm(_start), 'end': _hm(_end), 'items': _items}, widget.data.kgOn(widget.day))}',
                      style: t.bodySmall,
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          for (final (i, it) in _items.indexed) ...[
            _ItemCard(
              key: ObjectKey(it),
              item: it,
              last: widget.data.lastTime(it['name'] as String, widget.entry?['id'] as String? ?? ''),
              best: widget.data.bestLifts[it['name']],
              onChanged: () => setState(() {}),
              onRemove: () => setState(() => _items.removeAt(i)),
            ),
            const SizedBox(height: 10),
          ],
          BubbleButton(label: 'Add exercise', icon: Icons.add_rounded, height: 54, onPressed: _addExercise),
          const SizedBox(height: 12),
          CozyCard(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
            child: TextFormField(
              initialValue: _note,
              decoration: const InputDecoration(hintText: 'How did it feel? (note)', border: InputBorder.none),
              onChanged: (v) => _note = v,
            ),
          ),
          const SizedBox(height: 16),
          BubbleButton(
            label: 'Save workout',
            icon: Icons.check_rounded,
            color: Cozy.leafLight,
            ledge: Cozy.leaf,
            onPressed: _save,
          ),
          if (widget.entry != null)
            Center(
              child: TextButton.icon(
                onPressed: _delete,
                icon: const Icon(Icons.delete_outline_rounded, color: Cozy.coral),
                label: const Text('Delete workout'),
              ),
            ),
          const SizedBox(height: 16),
        ],
      ),
    );
  }
}

/// An empty set row. Typed on purpose: a bare {'kg': null} literal becomes a map of String to Null, which then refuses
/// the numbers you type and the next "+ Set" (that bug lost sets in 0.4.14).
Map<String, dynamic> _blankSet() => <String, dynamic>{'kg': null, 'reps': null};

class _TimeButton extends StatelessWidget {
  const _TimeButton({required this.label, required this.time, required this.onTap});
  final String label, time;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => InkWell(
    borderRadius: BorderRadius.circular(14),
    onTap: onTap,
    child: Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Column(
        children: [
          Text(label, style: Theme.of(context).textTheme.bodySmall),
          Text(time, style: Theme.of(context).textTheme.headlineSmall),
        ],
      ),
    ),
  );
}

/// One exercise, edited in place (the map is the screen's own). Lifts: a kg × reps row per set, "+ Set" copies the
/// last one, "Same as last time" copies your previous sets. Cardio: minutes, km, speed, incline.
class _ItemCard extends StatelessWidget {
  const _ItemCard({
    super.key,
    required this.item,
    required this.last,
    required this.best,
    required this.onChanged,
    required this.onRemove,
  });
  final Map<String, dynamic> item;
  final Map<String, dynamic>? last;
  final ({num kg, num reps, double e1rm})? best;
  final VoidCallback onChanged, onRemove;

  static String _show(Object? v) => v == null ? '' : (v is num && v == v.roundToDouble() ? '${v.round()}' : '$v');

  Widget _num(String label, Object? value, void Function(num?) set, {double width = 70}) => SizedBox(
    width: width,
    child: TextFormField(
      initialValue: _show(value),
      keyboardType: const TextInputType.numberWithOptions(decimal: true),
      textAlign: TextAlign.center,
      decoration: InputDecoration(labelText: label, isDense: true),
      onChanged: (v) => set(num.tryParse(v.replaceAll(',', '.'))),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final sets = item['sets'] as List?;
    final lastSets = last?['sets'] as List?;
    return CozyCard(
      padding: const EdgeInsets.fromLTRB(16, 8, 8, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                sets == null ? Icons.directions_run_rounded : Icons.fitness_center_rounded,
                color: Cozy.leaf,
                size: 20,
              ),
              const SizedBox(width: 8),
              Expanded(child: Text(item['name'] as String, style: t.titleMedium)),
              IconButton(
                tooltip: 'Remove',
                onPressed: onRemove,
                icon: const Icon(Icons.close_rounded, color: Cozy.inkSoft),
              ),
            ],
          ),
          if (last != null)
            Text(
              'Last time (${last!['day']}): ${itemText(last!).substring((item['name'] as String).length).trim()}',
              style: t.bodySmall,
            ),
          if (best != null)
            Text(
              'Best: ${_show(best!.kg)}×${best!.reps} · e1RM ${best!.e1rm.round()} kg',
              style: t.bodySmall?.copyWith(color: Cozy.leafDark),
            ),
          const SizedBox(height: 6),
          if (sets == null)
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final (key, label) in [('min', 'min'), ('km', 'km'), ('speed', 'km/h'), ('incline', 'incline %')])
                  _num(label, item[key], (n) => item[key] = n, width: 76),
              ],
            )
          else ...[
            for (final (i, s) in sets.indexed)
              Padding(
                key: ObjectKey(s),
                padding: const EdgeInsets.only(bottom: 6),
                child: Row(
                  children: [
                    SizedBox(width: 44, child: Text('Set ${i + 1}', style: t.bodySmall)),
                    _num('kg', s['kg'], (n) => s['kg'] = n),
                    const Padding(padding: EdgeInsets.symmetric(horizontal: 8), child: Text('×')),
                    _num('reps', s['reps'], (n) => s['reps'] = n),
                    const Spacer(),
                    IconButton(
                      onPressed: () {
                        sets.removeAt(i);
                        onChanged();
                      },
                      icon: const Icon(Icons.remove_circle_outline_rounded, color: Cozy.inkSoft),
                    ),
                  ],
                ),
              ),
            Wrap(
              spacing: 8,
              children: [
                TextButton.icon(
                  onPressed: () {
                    sets.add(sets.isEmpty ? _blankSet() : Map<String, dynamic>.from(sets.last as Map));
                    onChanged();
                  },
                  icon: const Icon(Icons.add_rounded),
                  label: const Text('Set'),
                ),
                if (lastSets != null && lastSets.isNotEmpty)
                  TextButton.icon(
                    onPressed: () {
                      sets
                        ..clear()
                        ..addAll([for (final s in lastSets) Map<String, dynamic>.from(s as Map)]);
                      onChanged();
                    },
                    icon: const Icon(Icons.replay_rounded),
                    label: const Text('Same as last time'),
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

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
    final q = _q.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');
    final words = q.split(' ');
    final hits = widget.names.where((n) => words.every(n.contains)).toList(); // "incline chest" finds the machine
    return Padding(
      padding: EdgeInsets.fromLTRB(20, 18, 20, 12 + MediaQuery.viewInsetsOf(context).bottom),
      child: SizedBox(
        height: MediaQuery.sizeOf(context).height * 0.6,
        child: Column(
          children: [
            TextField(
              autofocus: true,
              textCapitalization: TextCapitalization.none,
              decoration: const InputDecoration(
                prefixIcon: Icon(Icons.search_rounded),
                hintText: 'Search, or type any exercise',
              ),
              onChanged: (v) => setState(() => _q = v),
              onSubmitted: (_) => Navigator.pop(context, q), // Enter = exactly what you typed
            ),
            Expanded(
              child: ListView(
                children: [
                  if (q.isNotEmpty && !hits.contains(q))
                    Padding(
                      padding: const EdgeInsets.only(top: 10, bottom: 4),
                      child: BubbleButton(
                        label: 'Add "$q"',
                        icon: Icons.add_rounded,
                        color: Cozy.leafLight,
                        ledge: Cozy.leaf,
                        height: 50,
                        onPressed: () => Navigator.pop(context, q),
                      ),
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
