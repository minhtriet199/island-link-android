import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../link.dart';
import '../theme.dart';
import '../widgets/page.dart';

/// The PC screen, live, used like a touchscreen: tap clicks there, a quick second tap double-clicks, a finger that
/// moves drags (button held), a long press right-clicks. Two fingers: pinch zooms the picture, moving scrolls the
/// PC (or moves around while zoomed in), a two-finger tap right-clicks. The box below types live.
/// Video: DeskStream.kt / island-link-pc desktop.go, running only while this screen is open.
class RemoteScreen extends StatefulWidget {
  const RemoteScreen({super.key});

  @override
  State<RemoteScreen> createState() => _RemoteScreenState();
}

enum _Two { undecided, zoom, pan, scroll }

class _RemoteScreenState extends State<RemoteScreen> with WatchesPc {
  @override
  String get watchName => 'remote';

  static const _slop = 14.0; // a finger moving less than this is still a tap
  static const _scrollStep = 28.0;
  static const _longPress = Duration(milliseconds: 450);
  static const _maxZoom = 5.0;

  // the video
  int? _tex;
  int _w = 16, _h = 10;
  String? _shown, _error;
  List<String> _screens = const [];
  String? _pick; // picked here; null = Auto (the screen in use on the PC)
  StreamSubscription<Map<String, dynamic>>? _sub;
  late final AppLifecycleListener _life;
  Timer? _retry;

  // zoom: the box's content is scaled by _zoom and moved by _pan (box pixels)
  double _zoom = 1;
  Offset _pan = Offset.zero;
  Size _box = Size.zero;

  // touches
  final _pointers = <int, Offset>{};
  Offset _downAt = Offset.zero;
  DateTime _downTime = DateTime(0);
  bool _dragging = false, _used = false; // used: this touch already did its thing (long press, two fingers)
  Timer? _longTimer;
  Offset? _moveTo; // pending cursor spot, sent once a frame
  Timer? _moveTimer;
  // two fingers
  _Two _two = _Two.undecided;
  double _d0 = 1, _zoom0 = 1;
  Offset _c0 = Offset.zero, _pan0 = Offset.zero, _cLast = Offset.zero;
  double _scroll = 0;
  int _peak = 0;

  final _boxText = TextEditingController();
  String _typed = '';

  @override
  void initState() {
    super.initState(); // WatchesPc tells the PC "remote" is open first
    _sub = Link.on('desk').listen(_note);
    _life = AppLifecycleListener(onShow: _start, onHide: _stop);
    _start();
  }

  @override
  void dispose() {
    _stop();
    _sub?.cancel();
    _life.dispose();
    _longTimer?.cancel();
    _moveTimer?.cancel();
    _boxText.dispose();
    super.dispose();
  }

  Future<void> _start() async {
    _retry?.cancel();
    final tex = await Link.deskStart(_pick ?? '');
    if (!mounted) return Link.deskStop();
    setState(() {
      _tex = tex;
      _error = null;
    });
  }

  void _stop() {
    _retry?.cancel();
    Link.deskStop();
    _tex = null;
  }

  void _note(Map<String, dynamic> m) {
    if (!mounted || m['tex'] != _tex) return; // a note from a stream that was already replaced
    if (m['ended'] == true) {
      setState(() {
        _tex = null;
        _error = m['msg'] as String?;
      });
      _retry = Timer(const Duration(seconds: 2), _start); // the link came back, the PC restarted, …
      return;
    }
    setState(() {
      _shown = m['name'] as String? ?? _shown;
      _screens = (m['screens'] as List?)?.cast<String>() ?? _screens;
      _w = (m['w'] as num?)?.toInt() ?? _w;
      _h = (m['h'] as num?)?.toInt() ?? _h;
      _error = m['msg'] as String?;
    });
  }

  /// Picking a screen also puts the PC's mouse on it, so touches work where you look.
  void _pickScreen(String? name) {
    setState(() {
      _pick = name;
      _zoom = 1;
      _pan = Offset.zero;
    });
    _stop();
    _start();
  }

  static String _label(String name) => name.startsWith('eDP') ? 'Laptop' : name;

  // ── where a touch lands on the PC screen ──

  /// The video's place in the box (fitted, before zoom).
  Rect get _videoRect {
    final s = math.min(_box.width / _w, _box.height / _h);
    final size = Size(_w * s, _h * s);
    return Offset((_box.width - size.width) / 2, (_box.height - size.height) / 2) & size;
  }

  /// A spot in the box → the same spot on the PC screen (0..1 both ways), or null when it's beside the picture.
  Offset? _onScreen(Offset p) {
    final q = (p - _pan) / _zoom;
    final r = _videoRect;
    final f = Offset((q.dx - r.left) / r.width, (q.dy - r.top) / r.height);
    if (f.dx < 0 || f.dy < 0 || f.dx > 1 || f.dy > 1) return null;
    return f;
  }

  void _cursor(Offset p) {
    _moveTo = p;
    _moveTimer ??= Timer(const Duration(milliseconds: 16), _sendMove);
  }

  void _sendMove() {
    _moveTimer = null;
    final f = _moveTo == null ? null : _onScreen(_moveTo!);
    _moveTo = null;
    if (f != null && _shown != null) Link.send({'t': 'abs', 'what': _shown, 'x': f.dx, 'y': f.dy});
  }

  /// Cursor there now (not a frame later), then the button.
  void _at(Offset p, String button, {bool? down}) {
    if (down != false && _onScreen(p) == null) return; // beside the picture: nothing (a release always goes)
    _moveTimer?.cancel();
    _moveTo = p;
    _sendMove();
    if (down == null) {
      _btn(button, true);
      _btn(button, false);
    } else {
      _btn(button, down);
    }
  }

  void _btn(String button, bool on) => Link.send({'t': 'btn', 'what': button, 'on': on});

  // ── touches ──

  void _down(PointerDownEvent e) {
    _pointers[e.pointer] = e.localPosition;
    _peak = math.max(_peak, _pointers.length);
    if (_pointers.length == 1) {
      _downAt = e.localPosition;
      _downTime = DateTime.now();
      _dragging = _used = false;
      _longTimer = Timer(_longPress, () {
        if (_pointers.length == 1 && !_dragging) {
          _used = true;
          _at(_downAt, 'right');
        }
      });
    } else if (_pointers.length == 2) {
      _longTimer?.cancel();
      if (_dragging) _at(_downAt, 'left', down: false); // a second finger ends a drag
      _dragging = false;
      _used = true;
      final pts = _pointers.values.toList();
      _two = _Two.undecided;
      _d0 = math.max((pts[0] - pts[1]).distance, 1);
      _c0 = _cLast = (pts[0] + pts[1]) / 2;
      _zoom0 = _zoom;
      _pan0 = _pan;
      _scroll = 0;
    }
  }

  void _move(PointerMoveEvent e) {
    if (!_pointers.containsKey(e.pointer)) return;
    _pointers[e.pointer] = e.localPosition;
    if (_pointers.length == 1 && !_used) {
      if (!_dragging && (e.localPosition - _downAt).distance > _slop) {
        _longTimer?.cancel();
        _dragging = true;
        _at(_downAt, 'left', down: true); // press where the finger started, then follow it
      }
      if (_dragging) _cursor(e.localPosition);
    } else if (_pointers.length == 2) {
      _twoFingers();
    }
  }

  void _twoFingers() {
    final pts = _pointers.values.toList();
    final d = (pts[0] - pts[1]).distance, c = (pts[0] + pts[1]) / 2;
    if (_two == _Two.undecided) {
      if ((d - _d0).abs() > 24) {
        _two = _Two.zoom;
      } else if ((c - _c0).distance > 16) {
        _two = _zoom > 1.01 ? _Two.pan : _Two.scroll;
      } else {
        return;
      }
    }
    switch (_two) {
      case _Two.zoom:
        final z = (_zoom0 * d / _d0).clamp(1.0, _maxZoom);
        final q = (_c0 - _pan0) / _zoom0; // the content point under the fingers stays under them
        _setView(z, c - q * z);
      case _Two.pan:
        _setView(_zoom, _pan0 + (c - _c0));
      case _Two.scroll:
        _scroll += c.dy - _cLast.dy;
        final notches = (_scroll / _scrollStep).truncate();
        if (notches != 0) {
          Link.send({'t': 'scroll', 'y': notches});
          _scroll -= notches * _scrollStep;
        }
      case _Two.undecided:
    }
    _cLast = c;
  }

  /// Zoom and move, kept so the picture always fills the box it was fitted to (no empty edges).
  void _setView(double zoom, Offset pan) {
    setState(() {
      _zoom = zoom;
      _pan = Offset(pan.dx.clamp(_box.width * (1 - zoom), 0.0), pan.dy.clamp(_box.height * (1 - zoom), 0.0));
    });
  }

  void _up(PointerEvent e) {
    _pointers.remove(e.pointer);
    if (_pointers.isNotEmpty) return;
    _longTimer?.cancel();
    final quick = DateTime.now().difference(_downTime).inMilliseconds < 300;
    if (_dragging) {
      _at(e.localPosition, 'left', down: false);
    } else if (_peak >= 2 && _two == _Two.undecided && quick) {
      _at(_c0, 'right'); // two-finger tap
    } else if (!_used && quick) {
      _at(_downAt, 'left'); // two quick taps = the PC sees a double click
    }
    _dragging = false;
    _peak = 0;
  }

  // ── keys and typing ──

  void _key(String name) => Link.send({'t': 'key', 'what': name});

  /// Types the difference between the box and what's been typed, so keyboards that rewrite words still work.
  void _changed(String now) {
    var same = 0;
    while (same < now.length && same < _typed.length && now.codeUnitAt(same) == _typed.codeUnitAt(same)) {
      same++;
    }
    for (var i = _typed.length; i > same; i--) {
      _key('backspace');
    }
    if (now.length > same) Link.send({'t': 'type', 'text': now.substring(same)});
    _typed = now;
  }

  void _enter() {
    _key('enter');
    _boxText.clear();
    _typed = '';
  }

  @override
  Widget build(BuildContext context) => CozyPage(
    title: 'Remote',
    resize: true,
    child: Column(
      children: [
        if (_screens.length > 1) ...[
          SizedBox(
            height: 40,
            child: ListView(
              scrollDirection: Axis.horizontal,
              children: [
                for (final (label, name) in [('Auto', null), for (final s in _screens) (_label(s), s)])
                  Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: ChoiceChip(
                      label: Text(label),
                      selected: _pick == name,
                      selectedColor: Cozy.okBg,
                      backgroundColor: Cozy.card,
                      side: const BorderSide(color: Cozy.cardShadow),
                      onSelected: (_) => _pickScreen(name),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 8),
        ],
        Expanded(
          child: Container(
            decoration: ShapeDecoration(
              color: const Color(0xFF2B2622), // dark around the picture, like a screen bezel
              shape: RoundedSuperellipseBorder(borderRadius: BorderRadius.circular(32)),
            ),
            clipBehavior: Clip.antiAlias,
            child: LayoutBuilder(
              builder: (context, box) {
                _box = box.biggest;
                return Listener(
                  behavior: HitTestBehavior.opaque,
                  onPointerDown: _down,
                  onPointerMove: _move,
                  onPointerUp: _up,
                  onPointerCancel: _up,
                  child: _tex == null
                      ? Center(
                          child: Padding(
                            padding: const EdgeInsets.all(24),
                            child: Text(
                              _error ?? 'Connecting to your PC screen…',
                              textAlign: TextAlign.center,
                              style: const TextStyle(color: Color(0xFFE8DCC0), fontWeight: FontWeight.w700),
                            ),
                          ),
                        )
                      : Transform(
                          transform: Matrix4.identity()
                            ..translateByDouble(_pan.dx, _pan.dy, 0, 1)
                            ..scaleByDouble(_zoom, _zoom, 1, 1),
                          child: Stack(
                            children: [
                              Positioned.fromRect(
                                rect: _videoRect,
                                child: Texture(textureId: _tex!),
                              ),
                            ],
                          ),
                        ),
                );
              },
            ),
          ),
        ),
        const SizedBox(height: 10),
        SizedBox(
          height: 44,
          child: ListView(
            scrollDirection: Axis.horizontal,
            children: [
              for (final (label, name) in const [
                ('Esc', 'esc'),
                ('Tab', 'tab'),
                ('←', 'left'),
                ('↑', 'up'),
                ('↓', 'down'),
                ('→', 'right'),
                ('⌫', 'backspace'),
                ('Super', 'super'),
              ])
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: ActionChip(
                    label: Text(label),
                    backgroundColor: Cozy.card,
                    side: const BorderSide(color: Cozy.cardShadow),
                    onPressed: () => _key(name),
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 8),
        TextField(
          controller: _boxText,
          onChanged: _changed,
          onSubmitted: (_) => _enter(),
          textInputAction: TextInputAction.send,
          decoration: InputDecoration(
            hintText: 'Type on your PC',
            filled: true,
            fillColor: Cozy.card,
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(24), borderSide: BorderSide.none),
            suffixIcon: IconButton(
              icon: const Icon(Icons.keyboard_return_rounded),
              tooltip: 'Enter',
              onPressed: _enter,
            ),
          ),
        ),
      ],
    ),
  );
}
