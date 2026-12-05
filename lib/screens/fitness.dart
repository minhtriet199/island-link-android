import 'dart:async';

import 'package:flutter/material.dart';

import '../fit.dart';
import '../link.dart';
import '../theme.dart';
import '../widgets/page.dart';

/// Fitness: what's left today, tap-to-log foods, water, weight, gym, the week and your habits. Works offline; the
/// link syncs with the PC's `fit` tracker on connect and after every entry (FitStore.kt). Arrows switch the day,
/// so a forgotten meal can go on yesterday.
class FitnessScreen extends StatefulWidget {
  const FitnessScreen({super.key});

  @override
  State<FitnessScreen> createState() => _FitnessScreenState();
}

class _FitnessScreenState extends State<FitnessScreen> {
  FitData? _data;
  DateTime _day = DateTime.now();
  late final StreamSubscription<Map<String, dynamic>> _sub;

  String get _iso => isoDay(_day);
  bool get _today => _iso == isoDay(DateTime.now());

  @override
  void initState() {
    super.initState();
    _load();
    _sub = Link.on('fit').listen((_) => _load()); // the PC sent news
  }

  @override
  void dispose() {
    _sub.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    final d = await Fit.read();
    if (mounted) setState(() => _data = d);
  }

  Future<void> _do(Future<void> f) async {
    await f;
    await _load();
  }

  void _shiftDay(int by) {
    final next = _day.add(Duration(days: by));
    if (next.isAfter(DateTime.now())) return;
    setState(() => _day = next);
  }

  @override
  Widget build(BuildContext context) {
    final d = _data;
    return CozyPage(
      title: 'Fitness',
      child: d == null
          ? const Center(child: CircularProgressIndicator(color: Cozy.leaf))
          : RefreshIndicator(
              color: Cozy.leaf,
              onRefresh: _load,
              child: ListView(
                padding: EdgeInsets.zero,
                children: [
                  _DayPicker(day: _day, today: _today, onShift: _shiftDay),
                  const SizedBox(height: 12),
                  _Summary(d: d, day: _iso),
                  const SizedBox(height: 16),
                  _Foods(d: d, onEat: (p) => _do(Fit.eat(p, _iso)), onNew: _newFood),
                  const SizedBox(height: 16),
                  _DayLog(d: d, day: _iso, onRemove: (e) => _do(Fit.remove(e))),
                  const SizedBox(height: 12),
                  _QuickLogs(
                    onWater: () => _do(Fit.add('water', _iso, {'val': 250})),
                    onWeight: () => _askNumber('Weight', 'kg, after the toilet, before eating', 'weight'),
                    onSteps: () => _askNumber('Steps', 'from your phone or watch', 'steps'),
                    onGym: _gymNote,
                  ),
                  const SizedBox(height: 16),
                  _Week(d: d, selected: _iso, onPick: (day) => setState(() => _day = day)),
                  const SizedBox(height: 16),
                  _HabitsCard(h: d.habits(DateTime.now()), goalKg: d.plan['goalKg'] as num),
                  if (d.pending > 0) ...[
                    const SizedBox(height: 10),
                    Hint('${d.pending} waiting for your PC: they sync when it connects.'),
                  ],
                  const SizedBox(height: 12),
                ],
              ),
            ),
    );
  }

  Future<String?> _ask(String title, String hint, {bool number = true}) {
    final c = TextEditingController();
    return showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: Cozy.card,
        title: Text(title, style: Theme.of(ctx).textTheme.titleLarge),
        content: TextField(
          controller: c,
          autofocus: true,
          keyboardType: number ? const TextInputType.numberWithOptions(decimal: true) : TextInputType.text,
          decoration: InputDecoration(hintText: hint),
          onSubmitted: (v) => Navigator.pop(ctx, v),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, c.text), child: const Text('Log')),
        ],
      ),
    );
  }

  Future<void> _askNumber(String title, String hint, String kind) async {
    final v = num.tryParse((await _ask(title, hint))?.replaceAll(',', '.') ?? '');
    if (v != null && v > 0) await _do(Fit.add(kind, _iso, {'val': v}));
  }

  Future<void> _gymNote() async {
    final note = (await _ask('Gym', 'bench 60x5x4, squat 80x5', number: false))?.trim();
    if (note != null && note.isNotEmpty) await _do(Fit.add('gym', _iso, {'note': note}));
  }

  Future<void> _newFood() async {
    final name = TextEditingController(), kcal = TextEditingController(), prot = TextEditingController();
    final tags = <String>{};
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, set) => AlertDialog(
          backgroundColor: Cozy.card,
          title: Text('New food', style: Theme.of(ctx).textTheme.titleLarge),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: name,
                autofocus: true,
                decoration: const InputDecoration(hintText: 'Name (pho, com-ga…)'),
              ),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: kcal,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(hintText: 'kcal'),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: TextField(
                      controller: prot,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(hintText: 'protein g'),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 6,
                children: [
                  for (final t in ['sugar', 'snack', 'fried', 'drink', 'instant'])
                    FilterChip(
                      label: Text(t),
                      selected: tags.contains(t),
                      onSelected: (on) => set(() => on ? tags.add(t) : tags.remove(t)),
                    ),
                ],
              ),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Save & log')),
          ],
        ),
      ),
    );
    final k = num.tryParse(kcal.text);
    if (ok != true || name.text.trim().isEmpty || k == null) return;
    await _do(Fit.newFood(name.text, k, num.tryParse(prot.text) ?? 0, _iso, tags: tags.toList()));
  }
}

class _DayPicker extends StatelessWidget {
  const _DayPicker({required this.day, required this.today, required this.onShift});
  final DateTime day;
  final bool today;
  final void Function(int) onShift;

  static const _names = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];

  @override
  Widget build(BuildContext context) => Row(
    children: [
      IconButton(
        onPressed: () => onShift(-1),
        icon: const Icon(Icons.chevron_left_rounded, color: Cozy.ink),
      ),
      Expanded(
        child: Text(
          today ? 'Today' : '${_names[day.weekday - 1]} ${day.day}/${day.month}',
          textAlign: TextAlign.center,
          style: Theme.of(context).textTheme.titleLarge,
        ),
      ),
      IconButton(
        onPressed: today ? null : () => onShift(1),
        icon: Icon(Icons.chevron_right_rounded, color: today ? Cozy.paperDot : Cozy.ink),
      ),
    ],
  );
}

/// Big "kcal left", the bars, and the coach's note from plan.json.
class _Summary extends StatelessWidget {
  const _Summary({required this.d, required this.day});
  final FitData d;
  final String day;

  @override
  Widget build(BuildContext context) {
    final p = d.planFor(day);
    final t = d.totals(day);
    final kcal = p['kcal'] as num, prot = p['protein'] as num;
    final left = kcal - t.kcal;
    final kg = d.avgKg(DateTime.now());
    final note = p['note'] as String? ?? '';
    return Column(
      children: [
        CozyCard(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 18),
          child: Column(
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text(
                    '${left.abs().round()}',
                    style: const TextStyle(
                      fontFamily: 'Fredoka',
                      fontWeight: FontWeight.w700,
                      fontSize: 46,
                      height: 1,
                      color: Cozy.ink,
                    ),
                  ),
                  const SizedBox(width: 6),
                  Text(left < 0 ? 'kcal over' : 'kcal left', style: Theme.of(context).textTheme.titleMedium),
                  const Spacer(),
                  if (kg != null)
                    Transform.rotate(
                      angle: 0.06,
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                        decoration: BoxDecoration(color: Cozy.sun, borderRadius: BorderRadius.circular(18)),
                        child: Text('${kg.toStringAsFixed(1)} kg', style: Theme.of(context).textTheme.titleMedium),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 14),
              _Meter(label: 'Calories', value: t.kcal, goal: kcal, color: Cozy.sun),
              _Meter(label: 'Protein', value: t.prot, goal: prot, unit: ' g', color: Cozy.leaf, overIsGood: true),
              _Meter(
                label: 'Water',
                value: t.water,
                goal: p['waterMl'] as num,
                unit: ' ml',
                color: Cozy.sky,
                overIsGood: true,
              ),
              if (t.steps > 0)
                _Meter(label: 'Steps', value: t.steps, goal: p['steps'] as num, color: Cozy.coral, overIsGood: true),
            ],
          ),
        ),
        if (note.isNotEmpty) ...[
          const SizedBox(height: 26),
          SpeechBubble(tag: 'Coach', text: note, tagColor: Cozy.sky),
        ],
      ],
    );
  }
}

class _Meter extends StatelessWidget {
  const _Meter({
    required this.label,
    required this.value,
    required this.goal,
    required this.color,
    this.unit = '',
    this.overIsGood = false,
  });
  final String label, unit;
  final num value, goal;
  final Color color;
  final bool overIsGood; // protein / water / steps: going past the goal is fine

  @override
  Widget build(BuildContext context) {
    final over = value > goal && !overIsGood;
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Column(
        children: [
          Row(
            children: [
              Text(label, style: Theme.of(context).textTheme.bodySmall),
              const Spacer(),
              Text('${value.round()} / ${goal.round()}$unit', style: Theme.of(context).textTheme.bodyMedium),
            ],
          ),
          const SizedBox(height: 4),
          ClipRRect(
            borderRadius: BorderRadius.circular(8),
            child: LinearProgressIndicator(
              value: goal > 0 ? (value / goal).clamp(0, 1).toDouble() : 0,
              minHeight: 12,
              backgroundColor: Cozy.paperDot,
              color: over ? Cozy.coral : color,
            ),
          ),
        ],
      ),
    );
  }
}

/// Saved foods as chips (most used first, sugary ones marked) + New.
class _Foods extends StatelessWidget {
  const _Foods({required this.d, required this.onEat, required this.onNew});
  final FitData d;
  final void Function(Entry) onEat;
  final VoidCallback onNew;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text('Tap to log', style: Theme.of(context).textTheme.titleMedium),
      const SizedBox(height: 8),
      Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          for (final p in d.presetsByUse)
            ActionChip(
              backgroundColor: ((p['tags'] as List?) ?? const []).contains('sugar')
                  ? const Color(0xFFFBE0D6)
                  : Cozy.card,
              side: BorderSide.none,
              shape: const StadiumBorder(),
              label: Text('${p['name']}  ${(p['kcal'] as num).round()}', style: Theme.of(context).textTheme.bodyMedium),
              onPressed: () => onEat(p),
            ),
          ActionChip(
            backgroundColor: Cozy.okBg,
            side: BorderSide.none,
            shape: const StadiumBorder(),
            avatar: const Icon(Icons.add_rounded, color: Cozy.okInk, size: 18),
            label: const Text(
              'New',
              style: TextStyle(color: Cozy.okInk, fontWeight: FontWeight.w800),
            ),
            onPressed: onNew,
          ),
        ],
      ),
    ],
  );
}

/// The day's food, workouts and weigh-ins. Swipe one away to delete it (on both devices).
class _DayLog extends StatelessWidget {
  const _DayLog({required this.d, required this.day, required this.onRemove});
  final FitData d;
  final String day;
  final void Function(Entry) onRemove;

  static String _line(Entry e) => switch (e['k']) {
    'food' => '${e['name']}  ·  ${(e['kcal'] as num).round()} kcal  ·  ${(e['prot'] as num).round()} g',
    'gym' => '🏋  ${e['note']}',
    'weight' => '⚖  ${e['val']} kg',
    'water' => '💧  ${(e['val'] as num).round()} ml',
    'steps' => '👟  ${(e['val'] as num).round()} steps',
    _ => '${e['k']}  ${e['val'] ?? ''}',
  };

  @override
  Widget build(BuildContext context) {
    final items = d.on(day).where((e) => e['k'] != 'preset').toList();
    if (items.isEmpty) return const Hint('Nothing logged yet. Tap a food above.');
    return CozyCard(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Column(
        children: [
          for (final e in items)
            Dismissible(
              key: ValueKey(e['id']),
              direction: DismissDirection.endToStart,
              background: Container(
                alignment: Alignment.centerRight,
                padding: const EdgeInsets.only(right: 20),
                color: const Color(0xFFFBE0D6),
                child: const Icon(Icons.delete_rounded, color: Cozy.danger),
              ),
              onDismissed: (_) => onRemove(e),
              child: ListTile(
                dense: true,
                leading: Text('${e['time']}', style: Theme.of(context).textTheme.bodySmall),
                title: Text(_line(e), style: Theme.of(context).textTheme.bodyMedium),
              ),
            ),
        ],
      ),
    );
  }
}

class _QuickLogs extends StatelessWidget {
  const _QuickLogs({required this.onWater, required this.onWeight, required this.onSteps, required this.onGym});
  final VoidCallback onWater, onWeight, onSteps, onGym;

  @override
  Widget build(BuildContext context) {
    Widget b(String label, IconData icon, Color color, Color ledge, VoidCallback on) => Expanded(
      child: BubbleButton(label: label, icon: icon, color: color, ledge: ledge, height: 52, onPressed: on),
    );
    return Column(
      children: [
        Row(
          children: [
            b('+250 ml', Icons.water_drop_rounded, Cozy.sky, const Color(0xFF5FB3AB), onWater),
            const SizedBox(width: 10),
            b('Weight', Icons.monitor_weight_rounded, Cozy.sun, Cozy.sunDark, onWeight),
          ],
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            b('Gym', Icons.fitness_center_rounded, Cozy.leafLight, Cozy.leaf, onGym),
            const SizedBox(width: 10),
            b('Steps', Icons.directions_walk_rounded, Cozy.coral, const Color(0xFFD27A5C), onSteps),
          ],
        ),
      ],
    );
  }
}

/// Seven little bars: height = kcal vs that day's target, green = protein hit, pink = over; tap = open that day.
class _Week extends StatelessWidget {
  const _Week({required this.d, required this.selected, required this.onPick});
  final FitData d;
  final String selected;
  final void Function(DateTime) onPick;

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final w = d.weights;
    return CozyCard(
      padding: const EdgeInsets.fromLTRB(12, 14, 12, 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          for (var i = 6; i >= 0; i--)
            Builder(
              builder: (context) {
                final day = now.subtract(Duration(days: i));
                final iso = isoDay(day);
                final t = d.totals(iso), p = d.planFor(iso);
                final target = p['kcal'] as num;
                final color = t.kcal > target + 100
                    ? Cozy.coral
                    : t.prot >= (p['protein'] as num) * 0.9
                    ? Cozy.leaf
                    : Cozy.sun;
                return Expanded(
                  child: GestureDetector(
                    onTap: () => onPick(day),
                    child: Column(
                      children: [
                        if (d.on(iso, 'gym').isNotEmpty)
                          const Icon(Icons.fitness_center_rounded, size: 12, color: Cozy.leafDark),
                        Container(
                          width: 16,
                          height: 6 + 54 * (t.kcal / (target * 1.3)).clamp(0, 1).toDouble(),
                          decoration: BoxDecoration(
                            color: t.kcal > 0 ? color : Cozy.paperDot,
                            borderRadius: BorderRadius.circular(6),
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          'MTWTFSS'[day.weekday - 1],
                          style: TextStyle(
                            fontWeight: FontWeight.w900,
                            color: iso == selected ? Cozy.ink : Cozy.inkSoft,
                          ),
                        ),
                        Text(
                          w[iso]?.toStringAsFixed(1) ?? '·',
                          style: Theme.of(context).textTheme.bodySmall?.copyWith(fontSize: 10),
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
        ],
      ),
    );
  }
}

/// The habit numbers the coach watches too (last 7 days).
class _HabitsCard extends StatelessWidget {
  const _HabitsCard({required this.h, required this.goalKg});
  final Habits h;
  final num goalKg;

  @override
  Widget build(BuildContext context) {
    const white = TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: 14, height: 1.6);
    final change = h.weekChange == null
        ? 'compare next week'
        : '${h.weekChange! > 0 ? '+' : ''}${h.weekChange!.toStringAsFixed(1)} kg this week';
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(color: Cozy.night, borderRadius: BorderRadius.circular(26)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Last 7 days', style: Theme.of(context).textTheme.titleMedium?.copyWith(color: Cozy.sun)),
          const SizedBox(height: 6),
          Text('🔥 ${h.streak}-day streak · logged ${h.logged}/7', style: white),
          Text('🎯 on calories ${h.onKcal}/${h.logged} · protein ${h.onProt}/${h.logged}', style: white),
          Text('🍬 sugary ${h.sugar} · snacks ${h.snack} · late eating ${h.late}', style: white),
          Text('🏋 gym ${h.gym}x · avg ${h.avgKcal} kcal', style: white),
          if (h.avgKg != null)
            Text(
              '⚖ ${h.avgKg!.toStringAsFixed(1)} kg · $change · ${(h.avgKg! - goalKg).toStringAsFixed(1)} to go',
              style: white,
            ),
        ],
      ),
    );
  }
}
