import 'package:flutter/material.dart';

import '../link.dart';
import '../theme.dart';
import '../widgets/page.dart';

/// Phone screen on the PC: how it starts, and the one-time Accessibility switch that lets the PC's mouse control it.
/// The share itself runs in the background service (ScreenShare.kt), not in Flutter.
class ScreenScreen extends StatefulWidget {
  const ScreenScreen({super.key});

  @override
  State<ScreenScreen> createState() => _ScreenScreenState();
}

class _ScreenScreenState extends State<ScreenScreen> {
  bool? _control;
  late final AppLifecycleListener _life = AppLifecycleListener(onResume: _load); // back from Android's settings

  @override
  void initState() {
    super.initState();
    _life;
    _load();
  }

  @override
  void dispose() {
    _life.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final on = await Link.screenControlOn();
    if (mounted) setState(() => _control = on);
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return CozyPage(
      title: 'Screen',
      child: ListView(
        padding: EdgeInsets.zero,
        children: [
          const SizedBox(height: 10),
          const Icon(Icons.cast_rounded, size: 72, color: Color(0xFF6FB7D6)),
          const SizedBox(height: 12),
          Text('Your screen on the PC', textAlign: TextAlign.center, style: text.titleLarge),
          const SizedBox(height: 8),
          const Hint('Click “Show phone screen” in Island on the PC, tap the notification here, then Start now. '
              'Android asks every time; that tap can\'t be skipped.'),
          const SizedBox(height: 24),
          BubbleButton(label: 'Share my screen now', onPressed: Link.shareScreen),
          const SizedBox(height: 12),
          const Hint('Stop any time from the notification, or close the window on the PC.'),
          const SizedBox(height: 28),
          Text('Control with the PC mouse', textAlign: TextAlign.center, style: text.titleMedium),
          const SizedBox(height: 8),
          if (_control == true)
            const Hint('On. The PC can tap, swipe and type while you share.')
          else if (_control == false) ...[
            const Hint('Off: the PC can only watch. Turn on “Island Link: control from your PC” in Accessibility. '
                'If Android says it\'s restricted: App info → ⋮ → Allow restricted settings, then try again.'),
            const SizedBox(height: 12),
            BubbleButton(label: 'Open Accessibility', onPressed: Link.openControlSettings),
          ],
        ],
      ),
    );
  }
}
