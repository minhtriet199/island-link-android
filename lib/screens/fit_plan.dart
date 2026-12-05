import 'package:flutter/material.dart';

import '../fit.dart';
import '../link.dart';
import '../main.dart' show toast;
import '../theme.dart';
import '../widgets/page.dart';

const _weekday = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
String _label(DateTime d) => '${_weekday[d.weekday - 1]} ${d.day}/${d.month}';

/// plan.json changes go to the PC (the plan's home), which syncs them back to every phone.
Future<bool> savePlan(Map<String, Object?> patch) async {
  final ok = await Link.send({'t': 'fitplan', 'plan': patch});
  toast(ok ? 'Plan saved.' : "Your PC isn't connected, so the plan wasn't saved.");
  return ok;
}

/// Ask coach: pick the days to look at (several at once, e.g. yesterday's cheat day) and what to ask.
class AskCoachSheet extends StatefulWidget {
  const AskCoachSheet({super.key, required this.d});
  final FitData d;

  @override
  State<AskCoachSheet> createState() => _AskCoachSheetState();
}

class _AskCoachSheetState extends State<AskCoachSheet> {
  final _days = <String>{};
  final _own = TextEditingController();
  var _ask = 'check';

  static const _asks = {
    'check': ('Check in', ''),
    'analyze': (
      'Analyze these days',
      'Look at the days I picked: what went wrong or right, and what it means for my goal. Short.',
    ),
    'today': (
      'Plan today',
      'Make my plan for TODAY from the days I picked (e.g. after a cheat day): kcal + protein target, '
          'meal ideas, training or walk. Put it in "plan" "days" for today with a one-line note.',
    ),
    'week': (
      'Plan this week',
      'Plan the next 7 days from what you see: targets per day (gym days a bit higher), '
          'in "plan" "days" with a short note each. Tell me the plan in a few lines.',
    ),
  };

  @override
  void dispose() {
    _own.dispose();
    super.dispose();
  }

  void _send() {
    final own = _own.text.trim();
    final ask = own.isNotEmpty ? own : _asks[_ask]!.$2;
    Fit.askClaude(Fit.brief(widget.d, days: _days.toList(), ask: ask));
    Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final now = DateTime.now();
    return Padding(
      padding: EdgeInsets.fromLTRB(20, 18, 20, 16 + MediaQuery.viewInsetsOf(context).bottom),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Ask coach', style: t.titleLarge),
          const SizedBox(height: 10),
          Text('Days to look at in full (pick any)', style: t.bodySmall),
          const SizedBox(height: 6),
          SizedBox(
            height: 44,
            child: ListView(
              scrollDirection: Axis.horizontal,
              reverse: true, // today on the right, swipe back in time
              children: [
                for (var i = 0; i < 14; i++)
                  if (now.subtract(Duration(days: i)) case final day)
                    Padding(
                      padding: const EdgeInsets.only(left: 6),
                      child: FilterChip(
                        label: Text(switch (i) {
                          0 => 'Today',
                          1 => 'Yesterday',
                          _ => _label(day),
                        }),
                        selected: _days.contains(isoDay(day)),
                        selectedColor: Cozy.leafLight,
                        onSelected: (on) => setState(() => on ? _days.add(isoDay(day)) : _days.remove(isoDay(day))),
                      ),
                    ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          Text('Ask for', style: t.bodySmall),
          const SizedBox(height: 6),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final MapEntry(:key, value: (label, _)) in _asks.entries)
                ChoiceChip(
                  label: Text(label),
                  selected: _ask == key && _own.text.trim().isEmpty,
                  selectedColor: Cozy.sky,
                  onSelected: (_) => setState(() {
                    _ask = key;
                    _own.clear();
                  }),
                ),
            ],
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _own,
            minLines: 1,
            maxLines: 3,
            decoration: const InputDecoration(hintText: 'Or type your own question'),
            onChanged: (_) => setState(() {}),
          ),
          const SizedBox(height: 16),
          BubbleButton(
            label: 'Open in Claude',
            icon: Icons.chat_bubble_rounded,
            color: Cozy.sky,
            ledge: const Color(0xFF5FB3AB),
            height: 54,
            onPressed: _send,
          ),
        ],
      ),
    );
  }
}

/// Plan by hand: the lasting targets, and plans for single days (a lighter day after a cheat day, a gym day…).
/// The coach writes the same fields through Import.
class PlanScreen extends StatefulWidget {
  const PlanScreen({super.key, required this.d});
  final FitData d;

  @override
  State<PlanScreen> createState() => _PlanScreenState();
}

class _PlanScreenState extends State<PlanScreen> {
  static const _targets = [
    ('goalKg', 'Goal kg'),
    ('kcal', 'kcal / day'),
    ('protein', 'Protein g'),
    ('waterMl', 'Water ml'),
    ('steps', 'Steps'),
    ('lateHour', 'Late after (hour)'),
  ];
  late final Map<String, TextEditingController> _ctl;
  late Map<String, Map<String, dynamic>> _days;

  @override
  void initState() {
    super.initState();
    final p = widget.d.plan;
    _ctl = {for (final (k, _) in _targets) k: TextEditingController(text: _show(p[k]))};
    _days = {
      for (final MapEntry(:key, :value) in ((p['days'] as Map?) ?? const {}).entries)
        '$key': Map<String, dynamic>.from(value as Map),
    };
  }

  @override
  void dispose() {
    for (final c in _ctl.values) {
      c.dispose();
    }
    super.dispose();
  }

  static String _show(Object? v) => v == null ? '' : (v is num && v == v.roundToDouble() ? '${v.round()}' : '$v');

  Future<void> _saveTargets() async {
    final patch = {
      for (final MapEntry(:key, value: c) in _ctl.entries) key: ?num.tryParse(c.text.replaceAll(',', '.')),
    };
    await savePlan(patch);
  }

  /// Add or edit one day's plan (blank fields = that day uses the normal target).
  Future<void> _editDay([String? iso]) async {
    if (iso == null) {
      final now = DateTime.now();
      final picked = await showDatePicker(
        context: context,
        initialDate: now,
        firstDate: now.subtract(const Duration(days: 30)),
        lastDate: now.add(const Duration(days: 60)),
      );
      if (picked == null || !mounted) return;
      iso = isoDay(picked);
    }
    final day = iso;
    final result = await showDialog<(String, Map<String, dynamic>?)>(
      context: context,
      builder: (_) => _DayPlanDialog(day: day, old: _days[day], canRemove: _days.containsKey(day)),
    );
    if (result == null) return;
    final value = result.$2;
    final empty = value == null || value.isEmpty; // Remove, or every field blank = back to normal
    if (await savePlan({
      'days': {day: empty ? null : value},
    })) {
      setState(() => empty ? _days.remove(day) : _days[day] = value);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final today = isoDay(DateTime.now());
    final days = _days.keys.where((k) => k.compareTo(today) >= 0).toList()..sort();
    final past = _days.keys.where((k) => k.compareTo(today) < 0).toList()..sort((a, b) => b.compareTo(a));
    Widget dayTile(String iso) {
      final p = _days[iso]!;
      final bits = [
        if (p['kcal'] != null) '${_show(p['kcal'])} kcal',
        if (p['protein'] != null) '${_show(p['protein'])} g protein',
        if (p['steps'] != null) '${_show(p['steps'])} steps',
      ];
      return Material(
        type: MaterialType.transparency, // the card is coloured: keep the tap ripple visible
        child: ListTile(
          contentPadding: EdgeInsets.zero,
          leading: Icon(iso == today ? Icons.today_rounded : Icons.event_rounded, color: Cozy.leaf),
          title: Text(iso == today ? 'Today' : _label(DateTime.parse(iso)), style: t.titleMedium),
          subtitle: Text([if (bits.isNotEmpty) bits.join(' · '), if (p['note'] != null) '${p['note']}'].join('\n')),
          trailing: const Icon(Icons.edit_rounded, size: 18, color: Cozy.inkSoft),
          onTap: () => _editDay(iso),
        ),
      );
    }

    return CozyPage(
      title: 'Plan',
      resize: true,
      child: ListView(
        padding: EdgeInsets.zero,
        children: [
          CozyCard(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Every day', style: t.titleMedium),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 10,
                  runSpacing: 4,
                  children: [
                    for (final (k, label) in _targets)
                      SizedBox(
                        width: 140,
                        child: TextField(
                          controller: _ctl[k],
                          keyboardType: const TextInputType.numberWithOptions(decimal: true),
                          decoration: InputDecoration(labelText: label),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 12),
                Align(
                  alignment: Alignment.centerRight,
                  child: FilledButton.icon(
                    style: FilledButton.styleFrom(backgroundColor: Cozy.leaf),
                    onPressed: _saveTargets,
                    icon: const Icon(Icons.check_rounded),
                    label: const Text('Save targets'),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          CozyCard(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Day plans', style: t.titleMedium),
                Text('A different target or a note for one day. The coach can add these too.', style: t.bodySmall),
                for (final iso in days) dayTile(iso),
                if (days.isEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 10),
                    child: Text('None coming up.', style: t.bodyMedium),
                  ),
                TextButton.icon(
                  onPressed: _editDay,
                  icon: const Icon(Icons.add_rounded),
                  label: const Text('Plan a day'),
                ),
                if (past.isNotEmpty)
                  ExpansionTile(
                    tilePadding: EdgeInsets.zero,
                    title: Text('Past day plans (${past.length})', style: t.bodySmall),
                    children: [for (final iso in past.take(14)) dayTile(iso)],
                  ),
              ],
            ),
          ),
          const SizedBox(height: 16),
        ],
      ),
    );
  }
}

/// One day's plan. Owns its text boxes, so they live exactly as long as the dialog (closing animation included).
/// Pops ('save', fields) or ('remove', null).
class _DayPlanDialog extends StatefulWidget {
  const _DayPlanDialog({required this.day, required this.old, required this.canRemove});
  final String day;
  final Map<String, dynamic>? old;
  final bool canRemove;

  @override
  State<_DayPlanDialog> createState() => _DayPlanDialogState();
}

class _DayPlanDialogState extends State<_DayPlanDialog> {
  static const _fields = [('kcal', 'kcal'), ('protein', 'Protein g'), ('steps', 'Steps'), ('note', 'Plan / note')];
  late final _ctl = {
    for (final (k, _) in _fields) k: TextEditingController(text: _PlanScreenState._show(widget.old?[k])),
  };

  @override
  void dispose() {
    for (final c in _ctl.values) {
      c.dispose();
    }
    super.dispose();
  }

  Map<String, dynamic> get _value => {
    for (final (k, _) in _fields)
      if (_ctl[k]!.text.trim() case final v when v.isNotEmpty)
        k: k == 'note' ? v : num.tryParse(v.replaceAll(',', '.')),
  }..removeWhere((_, v) => v == null);

  @override
  Widget build(BuildContext context) => AlertDialog(
    backgroundColor: Cozy.card,
    title: Text('Plan for ${_label(DateTime.parse(widget.day))}', style: Theme.of(context).textTheme.titleLarge),
    content: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final (k, label) in _fields)
          TextField(
            controller: _ctl[k],
            keyboardType: k == 'note' ? TextInputType.text : const TextInputType.numberWithOptions(decimal: true),
            maxLines: k == 'note' ? 3 : 1,
            minLines: 1,
            decoration: InputDecoration(
              labelText: label,
              hintText: k == 'note' ? 'e.g. walk 30 min, no snacks' : 'normal',
            ),
          ),
      ],
    ),
    actions: [
      if (widget.canRemove)
        TextButton(onPressed: () => Navigator.pop(context, ('remove', null)), child: const Text('Remove')),
      TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
      FilledButton(onPressed: () => Navigator.pop(context, ('save', _value)), child: const Text('Save')),
    ],
  );
}
