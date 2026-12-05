import 'dart:async';
import 'dart:math';

import 'package:flutter/material.dart';

import '../fit.dart';
import '../link.dart';
import '../main.dart' show toast;
import '../theme.dart';
import '../widgets/page.dart';
import 'activity.dart';
import 'fit_plan.dart';
import 'gym.dart';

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
                  _DayPicker(day: _day, today: _today, onShift: _shiftDay, onPick: (d) => setState(() => _day = d)),
                  const SizedBox(height: 12),
                  _Summary(d: d, day: _iso),
                  const SizedBox(height: 14),
                  Row(
                    children: [
                      Expanded(
                        child: BubbleButton(
                          label: d.waiting.isEmpty ? 'Ask coach' : 'Ask coach (${d.waiting.length})',
                          icon: Icons.chat_bubble_rounded,
                          color: Cozy.sky,
                          ledge: const Color(0xFF5FB3AB),
                          height: 52,
                          onPressed: () => showModalBottomSheet<void>(
                            context: context,
                            backgroundColor: Cozy.paper,
                            isScrollControlled: true,
                            shape: const RoundedRectangleBorder(
                              borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
                            ),
                            builder: (_) => AskCoachSheet(d: d),
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: BubbleButton(
                          label: 'Import',
                          icon: Icons.download_rounded,
                          color: Cozy.leafLight,
                          ledge: Cozy.leaf,
                          height: 52,
                          onPressed: _importCoach,
                        ),
                      ),
                    ],
                  ),
                  Center(
                    child: TextButton.icon(
                      onPressed: () async {
                        await Navigator.of(context).push(MaterialPageRoute(builder: (_) => PlanScreen(d: d)));
                        await _load();
                      },
                      icon: const Icon(Icons.event_note_rounded, color: Cozy.leafDark),
                      label: Text('Plan: targets and day plans', style: Theme.of(context).textTheme.titleSmall),
                    ),
                  ),
                  const SizedBox(height: 16),
                  _Foods(d: d, onEat: (p) => _do(Fit.eat(p, _iso)), onNew: _newFood, onSearch: _pickFood),
                  const SizedBox(height: 16),
                  _DayLog(d: d, day: _iso, onRemove: (e) => _do(Fit.remove(e)), onEdit: _edit),
                  const SizedBox(height: 12),
                  _QuickLogs(
                    onWater: () => _do(Fit.add('water', _iso, {'val': 250})),
                    onWaterBack: () => _do(Fit.waterBack(d, _iso)),
                    onWeight: () => _askNumber('Weight', 'kg, after the toilet, before eating', 'weight'),
                    onSteps: () => _askNumber('Steps', 'from your phone or watch', 'steps'),
                    onMove: () async {
                      final logged = await showModalBottomSheet<bool>(
                        context: context,
                        backgroundColor: Cozy.paper,
                        isScrollControlled: true,
                        shape: const RoundedRectangleBorder(
                          borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
                        ),
                        builder: (_) => ActivitySheet(d: d, day: _iso),
                      );
                      if (logged == true) await _load();
                    },
                    onGym: () async {
                      await Navigator.of(context).push(
                        MaterialPageRoute(
                          builder: (_) => GymScreen(day: _iso, data: d),
                        ),
                      );
                      await _load();
                    },
                  ),
                  const SizedBox(height: 16),
                  _Week(d: d, selected: _iso, onPick: (day) => setState(() => _day = day)),
                  const SizedBox(height: 16),
                  _HabitsCard(h: d.habits(DateTime.now()), goalKg: d.plan['goalKg'] as num),
                  const SizedBox(height: 12),
                  _WaterReminder(remind: (d.plan['remind'] as Map<String, dynamic>?) ?? const {}, onSaved: _load),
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

  /// Import from Claude: you paste (or type) the coach's reply into a box; nothing reads the clipboard by itself.
  Future<void> _importCoach() async {
    final box = TextEditingController();
    final text = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: Cozy.card,
        title: Text('Import from Claude', style: Theme.of(ctx).textTheme.titleLarge),
        content: TextField(
          controller: box,
          autofocus: true,
          minLines: 4,
          maxLines: 10,
          decoration: const InputDecoration(hintText: "Paste Claude's reply here (the ```fit block is enough)"),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, box.text), child: const Text('Import')),
        ],
      ),
    );
    if (text == null || text.trim().isEmpty) return;
    final done = await Fit.importCoach(text, _iso, _data!);
    toast(switch (done) {
      null => "No fit block in that text: copy Claude's whole reply.",
      '' => 'The block was empty.',
      _ => done,
    });
    await _load();
  }

  /// "Log food": every saved food with a search box; a name that isn't saved yet becomes "New food".
  Future<void> _pickFood() async {
    final all = _data!.presetsByUse;
    final picked = await showModalBottomSheet<Object>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Cozy.paper,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(28))),
      builder: (ctx) => _FoodSearch(foods: all),
    );
    switch (picked) {
      case Entry p:
        await _do(Fit.eat(p, _iso));
      case ('name', String name):
        await _do(Fit.logName(name, _iso));
        toast('Logged $name: tap Ask coach and it fills in the kcal.');
      case ('new', String name):
        await _newFood(name);
    }
  }

  /// Edit one entry: its time and what it holds (food: name, kcal, protein · gym: note · others: the number).
  Future<void> _edit(Entry e) async {
    final kind = e['k'] as String;
    if (kind == 'gym') {
      await Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => GymScreen(day: _iso, data: _data!, entry: e),
        ),
      );
      return _load();
    }
    String text(Object? v) => v is num && v == v.roundToDouble() ? '${v.round()}' : '${v ?? ''}';
    final fields = switch (kind) {
      'food' => {'name': 'Food', 'kcal': 'kcal', 'prot': 'protein g'},
      'move' => {'name': 'Activity', 'min': 'minutes', 'burn': 'kcal burned (blank = estimate)'},
      _ => {
        'val': {'weight': 'kg', 'water': 'ml', 'steps': 'steps', 'waist': 'cm'}[kind] ?? 'value',
      },
    };
    final ctl = {for (final f in fields.keys) f: TextEditingController(text: text(e[f]))};
    var time = e['time'] as String? ?? '12:00';
    final result = await showDialog<String>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, set) => AlertDialog(
          backgroundColor: Cozy.card,
          title: Text('Edit', style: Theme.of(ctx).textTheme.titleLarge),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.schedule_rounded, color: Cozy.ink),
                title: Text(time, style: Theme.of(ctx).textTheme.titleMedium),
                subtitle: const Text('Tap to change the time'),
                onTap: () async {
                  final p = time.split(':').map(int.parse).toList();
                  final t = await showTimePicker(
                    context: ctx,
                    initialTime: TimeOfDay(hour: p[0], minute: p[1]),
                  );
                  if (t == null) return;
                  set(() => time = '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}');
                },
              ),
              for (final f in fields.entries)
                TextField(
                  controller: ctl[f.key],
                  keyboardType: f.key == 'name' || f.key == 'note'
                      ? TextInputType.text
                      : const TextInputType.numberWithOptions(decimal: true),
                  decoration: InputDecoration(labelText: f.value),
                ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, 'delete'),
              child: const Text('Delete', style: TextStyle(color: Cozy.danger)),
            ),
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
            FilledButton(onPressed: () => Navigator.pop(ctx, 'save'), child: const Text('Save')),
          ],
        ),
      ),
    );
    switch (result) {
      case 'delete':
        await _do(Fit.remove(e));
      case 'save':
        final changes = <String, Object?>{'time': time};
        for (final MapEntry(:key, value: c) in ctl.entries) {
          final v = c.text.trim();
          if (key == 'name' || key == 'note') {
            if (v.isNotEmpty) {
              changes[key] = key == 'name' && kind == 'food' ? v.toLowerCase().replaceAll(RegExp(r'[\s,]+'), '-') : v;
            }
          } else if (num.tryParse(v.replaceAll(',', '.')) case final n?) {
            changes[key] = n;
          } else if (key == 'burn') {
            changes[key] = null; // blank: back to the estimate
          }
        }
        await _do(Fit.update(e, changes));
    }
  }

  Future<void> _newFood([String start = '']) async {
    final name = TextEditingController(text: start), kcal = TextEditingController(), prot = TextEditingController();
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
  const _DayPicker({required this.day, required this.today, required this.onShift, required this.onPick});
  final DateTime day;
  final bool today;
  final void Function(int) onShift;
  final void Function(DateTime) onPick;

  /// Tap the date: a calendar to jump to any day up to today.
  Future<void> _calendar(BuildContext context) async {
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: day,
      firstDate: DateTime(now.year - 2),
      lastDate: now,
      builder: (ctx, child) => Theme(
        data: Theme.of(ctx).copyWith(
          colorScheme: ColorScheme.fromSeed(seedColor: Cozy.leaf, surface: Cozy.paper),
        ),
        child: child!,
      ),
    );
    if (picked != null) onPick(picked);
  }

  static const _names = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];

  @override
  Widget build(BuildContext context) => Row(
    children: [
      IconButton(
        onPressed: () => onShift(-1),
        icon: const Icon(Icons.chevron_left_rounded, color: Cozy.ink),
      ),
      Expanded(
        child: TextButton.icon(
          onPressed: () => _calendar(context),
          icon: const Icon(Icons.calendar_month_rounded, color: Cozy.leaf),
          label: Text(
            today ? 'Today' : '${_names[day.weekday - 1]} ${day.day}/${day.month}',
            style: Theme.of(context).textTheme.titleLarge,
          ),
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
    final range = leftRange(kcal, t.kcal);
    final over = range.$2 < 0;
    final burned = d.burned(day);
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
                    // a range: food kcal are estimates (leftRange: ±10 %, rounded to 50)
                    over ? '${-range.$2}–${-range.$1}' : '${max(range.$1, 0)}–${range.$2}',
                    style: const TextStyle(
                      fontFamily: 'Fredoka',
                      fontWeight: FontWeight.w700,
                      fontSize: 38,
                      height: 1,
                      color: Cozy.ink,
                    ),
                  ),
                  const SizedBox(width: 6),
                  Text(over ? 'kcal over' : 'kcal left', style: Theme.of(context).textTheme.titleMedium),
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
              if (burned > 0)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(
                    '🔥 ~$burned kcal burned by moving (bonus: your target already counts normal activity)',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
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

/// Big "Log food" (search everything), then the usual foods: a two-row strip that scrolls sideways + a small "+".
class _Foods extends StatelessWidget {
  const _Foods({required this.d, required this.onEat, required this.onNew, required this.onSearch});
  final FitData d;
  final void Function(Entry) onEat;
  final VoidCallback onNew, onSearch;

  @override
  Widget build(BuildContext context) {
    final foods = d.presetsByUse;
    Widget chips(int row) => Row(
      children: [
        for (var i = row; i < foods.length; i += 2)
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: FoodChip(food: foods[i], onTap: () => onEat(foods[i])),
          ),
      ],
    );
    return Column(
      children: [
        BubbleButton(label: 'Log food', icon: Icons.restaurant_rounded, onPressed: onSearch),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [chips(0), const SizedBox(height: 8), chips(1)],
                ),
              ),
            ),
            const SizedBox(width: 8),
            RoundButton(icon: Icons.add_rounded, tooltip: 'New food', onPressed: onNew),
          ],
        ),
      ],
    );
  }
}

/// One saved food: name + kcal; sugary ones are peach.
class FoodChip extends StatelessWidget {
  const FoodChip({super.key, required this.food, required this.onTap});
  final Entry food;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => ActionChip(
    backgroundColor: ((food['tags'] as List?) ?? const []).contains('sugar') ? const Color(0xFFFBE0D6) : Cozy.card,
    side: BorderSide.none,
    shape: const StadiumBorder(),
    label: Text('${food['name']}  ${(food['kcal'] as num).round()}', style: Theme.of(context).textTheme.bodyMedium),
    onPressed: onTap,
  );
}

/// The "Log food" sheet: type to filter; pops the picked food, or the typed name for a new one.
class _FoodSearch extends StatefulWidget {
  const _FoodSearch({required this.foods});
  final List<Entry> foods;

  @override
  State<_FoodSearch> createState() => _FoodSearchState();
}

class _FoodSearchState extends State<_FoodSearch> {
  String _q = '';

  @override
  Widget build(BuildContext context) {
    final q = _q.trim().toLowerCase();
    final hits = widget.foods.where((f) => (f['name'] as String).contains(q.replaceAll(' ', '-'))).toList();
    return Padding(
      padding: EdgeInsets.fromLTRB(20, 18, 20, 12 + MediaQuery.viewInsetsOf(context).bottom),
      child: SizedBox(
        height: MediaQuery.sizeOf(context).height * 0.6,
        child: Column(
          children: [
            TextField(
              autofocus: true,
              decoration: const InputDecoration(prefixIcon: Icon(Icons.search_rounded), hintText: 'What did you eat?'),
              onChanged: (v) => setState(() => _q = v),
              onSubmitted: (_) =>
                  Navigator.pop(context, hits.length == 1 ? hits.first : (q.isEmpty ? null : _q.trim())),
            ),
            const SizedBox(height: 8),
            Expanded(
              child: ListView(
                children: [
                  if (q.isNotEmpty && !hits.any((f) => f['name'] == q.replaceAll(' ', '-'))) ...[
                    // the usual way: just the name, the coach estimates kcal / protein later
                    ListTile(
                      leading: const Icon(Icons.add_circle_rounded, color: Cozy.leaf),
                      title: Text('Log "${_q.trim()}"', style: Theme.of(context).textTheme.bodyMedium),
                      subtitle: const Text("Don't know the kcal? The coach fills it in"),
                      onTap: () => Navigator.pop(context, ('name', _q.trim())),
                    ),
                    ListTile(
                      leading: const Icon(Icons.edit_note_rounded, color: Cozy.inkSoft),
                      title: Text('New food with kcal…', style: Theme.of(context).textTheme.bodyMedium),
                      onTap: () => Navigator.pop(context, ('new', _q.trim())),
                    ),
                  ],
                  for (final f in hits)
                    ListTile(
                      title: Text('${f['name']}', style: Theme.of(context).textTheme.bodyMedium),
                      subtitle: Text('${(f['kcal'] as num).round()} kcal · ${(f['prot'] as num).round()} g protein'),
                      trailing: const Icon(Icons.add_rounded, color: Cozy.inkSoft),
                      onTap: () => Navigator.pop(context, f),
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

/// The day's food, workouts and weigh-ins. Tap one to edit it, swipe it away to delete it (on both devices).
class _DayLog extends StatelessWidget {
  const _DayLog({required this.d, required this.day, required this.onRemove, required this.onEdit});
  final FitData d;
  final String day;
  final void Function(Entry) onRemove, onEdit;

  String _line(Entry e) => switch (e['k']) {
    'food' when e['est'] == true => '${e['name']}  ·  ? kcal (coach)',
    'food' => '${e['name']}  ·  ${(e['kcal'] as num).round()} kcal  ·  ${(e['prot'] as num).round()} g',
    'gym' => '🏋  ${gymText(e)}  ·  🔥 ~${burnOf(e, d.kgOn(day))} kcal',
    'move' => '🚶  ${moveText(e)}  ·  🔥 ~${burnOf(e, d.kgOn(day))} kcal',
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
                onTap: () => onEdit(e),
                trailing: const Icon(Icons.edit_rounded, size: 16, color: Cozy.inkSoft),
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
  const _QuickLogs({
    required this.onWater,
    required this.onWaterBack,
    required this.onWeight,
    required this.onSteps,
    required this.onGym,
    required this.onMove,
  });
  final VoidCallback onWater, onWaterBack, onWeight, onSteps, onGym, onMove;

  @override
  Widget build(BuildContext context) {
    Widget b(String label, IconData icon, Color color, Color ledge, VoidCallback on) => Expanded(
      child: BubbleButton(label: label, icon: icon, color: color, ledge: ledge, height: 52, onPressed: on),
    );
    return Column(
      children: [
        Row(
          children: [
            RoundButton(icon: Icons.remove_rounded, tooltip: 'Take back the last water', onPressed: onWaterBack),
            const SizedBox(width: 8),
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
            b('Activity', Icons.directions_run_rounded, Cozy.coral, const Color(0xFFD27A5C), onMove),
          ],
        ),
        const SizedBox(height: 10),
        Row(children: [b('Steps', Icons.directions_walk_rounded, Cozy.sky, const Color(0xFF5FB3AB), onSteps)]),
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

/// plan.json "remind": the phone's water reminder. Saved on the PC (the plan's home), so it needs the link.
class _WaterReminder extends StatelessWidget {
  const _WaterReminder({required this.remind, required this.onSaved});
  final Map<String, dynamic> remind;
  final VoidCallback onSaved;

  @override
  Widget build(BuildContext context) {
    final every = (remind['water'] as num?) ?? 90;
    final from = remind['from'] ?? '08:00', to = remind['to'] ?? '22:00';
    Future<void> set(num minutes) async {
      await Fit.savePlan({
        'remind': {...remind, 'water': minutes, 'from': from, 'to': to},
      });
      toast(minutes > 0 ? 'Water reminder every $minutes min.' : 'Water reminder off.');
      onSaved();
    }

    return CozyCard(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      child: SwitchListTile(
        value: every > 0,
        activeThumbColor: Cozy.leaf,
        title: Text('💧 Water reminder', style: Theme.of(context).textTheme.titleMedium),
        subtitle: Text(every > 0 ? 'After $every min without water, $from–$to' : 'Off'),
        onChanged: (on) => set(on ? 90 : 0),
      ),
    );
  }
}
