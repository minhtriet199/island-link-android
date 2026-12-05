import 'package:flutter/material.dart';

import '../fit.dart';
import '../theme.dart';

/// Log an activity outside the gym (walk, cleaning, moving stuff, sport): what, how long, when (now, earlier, or
/// planned later like "cleaning at 6pm"), with a live kcal-burned estimate from your weight. Pops true when logged.
class ActivitySheet extends StatefulWidget {
  const ActivitySheet({super.key, required this.d, required this.day});
  final FitData d;
  final String day;

  @override
  State<ActivitySheet> createState() => _ActivitySheetState();
}

class _ActivitySheetState extends State<ActivitySheet> {
  static const common = [
    'walk',
    'brisk walk',
    'walking around + vacuum',
    'heavy cleaning',
    'moving furniture / boxes',
    'stairs',
    'bike',
    'badminton',
    'football',
    'swim',
  ];
  final _name = TextEditingController(), _min = TextEditingController(text: '30');
  var _time = TimeOfDay.now();

  @override
  void dispose() {
    _name.dispose();
    _min.dispose();
    super.dispose();
  }

  num get _minutes => num.tryParse(_min.text.replaceAll(',', '.')) ?? 0;
  String get _hm => '${_time.hour.toString().padLeft(2, '0')}:${_time.minute.toString().padLeft(2, '0')}';

  Future<void> _log() async {
    final name = _name.text.trim().toLowerCase();
    if (name.isEmpty || _minutes <= 0) return;
    await Fit.add('move', widget.day, {'name': name, 'min': _minutes}, time: _hm);
    if (mounted) Navigator.pop(context, true);
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final name = _name.text.trim();
    final kcal = burnOf({'k': 'move', 'name': name, 'min': _minutes}, widget.d.kgOn(widget.day));
    return Padding(
      padding: EdgeInsets.fromLTRB(20, 18, 20, 16 + MediaQuery.viewInsetsOf(context).bottom),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Activity', style: t.titleLarge),
          const SizedBox(height: 10),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final a in common)
                ChoiceChip(
                  label: Text(a),
                  selected: name == a,
                  selectedColor: Cozy.leafLight,
                  onSelected: (_) => setState(() => _name.text = a),
                ),
            ],
          ),
          const SizedBox(height: 8),
          TextField(
            controller: _name,
            decoration: const InputDecoration(labelText: 'Or type it (e.g. cooking, gardening)'),
            onChanged: (_) => setState(() {}),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              SizedBox(
                width: 110,
                child: TextField(
                  controller: _min,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  decoration: const InputDecoration(labelText: 'Minutes'),
                  onChanged: (_) => setState(() {}),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: TextButton.icon(
                  onPressed: () async {
                    final picked = await showTimePicker(context: context, initialTime: _time);
                    if (picked != null) setState(() => _time = picked);
                  },
                  icon: const Icon(Icons.schedule_rounded),
                  label: Text('at $_hm (tap to change)'),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Text(
            name.isEmpty ? 'Pick or type an activity.' : '🔥 about $kcal kcal burned (an estimate from your weight)',
            style: t.titleMedium?.copyWith(color: Cozy.leafDark),
          ),
          const SizedBox(height: 14),
          BubbleButton(
            label: 'Log activity',
            icon: Icons.check_rounded,
            color: Cozy.leafLight,
            ledge: Cozy.leaf,
            height: 54,
            onPressed: name.isEmpty || _minutes <= 0 ? null : _log,
          ),
        ],
      ),
    );
  }
}
