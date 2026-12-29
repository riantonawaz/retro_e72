// The E72 hardware emulation as a Flutter app: the phone's own ROM boots in a native thread; the app
// draws the E72 (skin.dart: the picture in assets, or plain keys) with the panel's picture in its screen, and its keys, touched on the
// picture, go to the keypad matrix. The firmware is not in the app: the first start (setup.dart) downloads a ROM
// package into Documents/e72.
import 'dart:async';
import 'dart:ffi' hide Size;
import 'dart:ui' as ui;

import 'package:ffi/ffi.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'e72_native.dart';
import 'fingers.dart';
import 'machine.dart';
import 'settings.dart';
import 'setup.dart';
import 'keys.dart';
import 'skin.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await lookForSkinPicture();
  SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);
  SystemChrome.setEnabledSystemUIMode(SystemUiMode.manual, overlays: [SystemUiOverlay.bottom]);
SystemChrome.setSystemUIOverlayStyle(const SystemUiOverlayStyle(systemNavigationBarColor: _bg));runApp(const E72App());
}

const _bg = Color(0xff000000);
const _panel = Color(0xff1d1f24);
const _accent = Color(0xff7fd1b9);

class E72App extends StatelessWidget {
  const E72App({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Nokia E72',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        brightness: Brightness.dark,
        scaffoldBackgroundColor: _bg,
        colorScheme: ColorScheme.fromSeed(seedColor: _accent, brightness: Brightness.dark),
      ),
      home: const StartGate(),
    );
  }
}

/// Opens the first-start page until it has been through once (config.setupDone) and whenever the ROM is not there, then the phone.
class StartGate extends StatefulWidget {
  const StartGate({super.key});

  @override
  State<StartGate> createState() => _StartGateState();
}

class _StartGateState extends State<StartGate> {
  final _machine = Machine();
  bool _ready = false;

  @override
  void initState() {
    super.initState();
    _machine.init().then((_) {
      if (mounted) setState(() => _ready = true);
    });
  }

  @override
  Widget build(BuildContext context) {
    if (!_ready) return const Scaffold(body: Center(child: CircularProgressIndicator()));
    if (!_machine.config.setupDone || !_machine.romReady) {
      return SetupPage(machine: _machine, onDone: () => setState(() {}));
    }
    return EmulatorPage(machine: _machine);
  }
}

class EmulatorPage extends StatefulWidget {
  final Machine machine;
  const EmulatorPage({super.key, required this.machine});

  @override
  State<EmulatorPage> createState() => _EmulatorPageState();
}

class _EmulatorPageState extends State<EmulatorPage> {
  Skin? _skin;
  late final Machine _machine = widget.machine;
  late final AppLifecycleListener _life;

  final _image = ValueNotifier<ui.Image?>(null);
  final _status = ValueNotifier<String>('Getting ready…');
  final Pointer<Uint8> _pixels = calloc<Uint8>(lcdW * lcdH * 4);
  Timer? _timer;
  int _lastFrames = -1, _fpsFrames = 0, _lastCount = 0;
  DateTime? _lastAt;
  bool _decoding = false;
  final _held = <int, int>{}; // pointer or key id -> scan
  final _fn = FnState();
  final _fingers = Fingers();
  final _focus = FocusNode();

  bool get _started => _machine.running;

  @override
  void initState() {
    super.initState();
    // Going to the background (iOS may end the app there): the machine is saved.
    _life = AppLifecycleListener(onStateChange: (st) {
      debugPrint('e72: lifecycle $st');
      if (st != AppLifecycleState.resumed) _letGo(); // what is let go outside the app is not told to it
      if (st == AppLifecycleState.hidden) {
        _machine.save().then((ok) => debugPrint('e72: saved on $st: $ok'));
      }
    });
    _fingers.onDown = _down;
    _fingers.onUp = _up;
    // Android's activity says when no finger is on the screen (MainActivity.kt)
    const MethodChannel('e72/fingers').setMethodCallHandler((_) async => _fingers.clear());
    _TopBar.channel.setMethodCallHandler((c) async { if (c.method == 'side') _TopBar.camera.value = c.arguments as int; });
    _machine.onCardUpdated = () => _say('Memory card updated from its folder');
    _machine.addListener(() {
      if (mounted) setState(() {});
    });
    _init();
  }

  Future<void> _init() async {
    final skin = await _loadSkin();
    _machine.start();
    if (!mounted) return;
    await _checkFolder();
    if (!mounted) return;
    setState(() => _skin = skin);
    _timer = Timer.periodic(const Duration(milliseconds: 8), (_) => _tick());
  }

  Future<void> _checkFolder() async {
    if (!_machine.config.sdOn) return;
    await _machine.checkFolder();
    if (_machine.cardProblem != null && mounted) _say('The memory card\'s folder cannot be used. Choose it again in Settings.', seconds: 10);
  }

  Future<Skin> _loadSkin() async => _machine.config.skinOn && skinPictureThere ? await Skin.load() : Skin.plain();

  void _resetCounters() {
    _lastFrames = -1;
    _fpsFrames = 0;
    _lastCount = 0;
    _lastAt = null;
  }

  void _tick() {
    if (!_started) return;
    final n = e72_icount();
    if (n < 0) {
      _status.value = 'The phone has stopped (code ${n + 1000000}), see e72hw.log';
      return;
    }
    final frames = e72_frames();
    if (frames != _lastFrames && frames > 0 && !_decoding) {
      _lastFrames = e72_frame(_pixels);
      _decoding = true;
      final copy = Uint8List.fromList(_pixels.asTypedList(lcdW * lcdH * 4));
      ui.decodeImageFromPixels(copy, lcdW, lcdH, ui.PixelFormat.rgba8888, (img) {
        _decoding = false;
        final old = _image.value;
        _image.value = img;
        old?.dispose();
      });
    }
    final now = DateTime.now();
    final last = _lastAt;
    if (last == null || now.difference(last).inMilliseconds >= 1000) {
      if (last != null) {
        final s = now.difference(last).inMicroseconds / 1e6;
        final mips = (n - _lastCount) / s / 1e6;
        final fps = (frames - _fpsFrames) / s;
        _status.value = !_machine.config.statsOn
            ? ''
            : '${fps.toStringAsFixed(1)} fps · ${(n / 1e9).toStringAsFixed(2)}G instructions · '
                '${mips.toStringAsFixed(0)} M/s · phone time ${(n / phoneRate(_machine.fastRunning)).toStringAsFixed(0)} s';
      }
      _fpsFrames = frames;
      _lastCount = n;
      _lastAt = now;
    }
  }

  void _down(int id, int scan) {
    if (!_started) return;
    final old = _held.remove(id);
    if (old != null) e72_key(old, 0);
    scan = _fn.down(scan);
    if (comboFn(scan) != 0) {
      _combo(scan);
    } else {
      _held[id] = scan;
      e72_key(scan, 1);
    }
    HapticFeedback.selectionClick();
  }

  /// A character that takes two keys (? is Fn+K): the first is held while the second is pressed.
  Future<void> _combo(int scan) async {
    const gap = Duration(milliseconds: 90);
    for (final (key, down) in [(comboFn(scan), 1), (scan & 0xff, 1), (scan & 0xff, 0), (comboFn(scan), 0)]) {
      if (!_started) return;
      e72_key(key, down);
      await Future<void>.delayed(gap);
    }
  }

  void _up(int id) {
    final scan = _held.remove(id);
    if (scan == null) return;
    _fn.up(scan);
    if (_started) e72_key(scan, 0);
  }

  /// Every key let go: the fingers' and the keyboard's.
  void _letGo() {
    _fingers.clear();
    for (final id in _held.keys.toList()) {
      _up(id);
    }
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent e) {
    final scan = hardwareScan(e.logicalKey);
    if (scan == null) return KeyEventResult.ignored;
    final id = 0x40000000 | e.physicalKey.usbHidUsage;
    if (e is KeyDownEvent) _down(id, scan);
    if (e is KeyUpEvent) _up(id);
    return KeyEventResult.handled;
  }

  void _say(String text, {int seconds = 2}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text), duration: Duration(seconds: seconds)));
  }

  Future<void> _menu(String what) async {
    switch (what) {
      case 'save':
        _say(await _machine.save() ? 'Phone saved' : 'Could not save');
      case 'restart':
        if (await _confirm('Restart the phone?', 'The phone goes off and on again. Its settings, messages and files on drive C: are kept.')) {
          _image.value = null;
          _resetCounters();
          await _machine.restart(StartMode.keepFlash);
        }
      case 'fresh':
        if (await _confirm('New phone?', 'Clears everything the phone has stored (settings, drive C:), as if just bought. The old saved phone is renamed to state.e72.old.')) {
          _image.value = null;
          _resetCounters();
          await _machine.restart(StartMode.fresh);
        }
      case 'side':
        if (_started) _showSideKeys();
      case 'stats':       // (that the phone has stopped or is being saved is shown all the same)
        setState(() => _machine.config.statsOn = !_machine.config.statsOn);
        _machine.saveConfig();
        _status.value = '';
      case 'settings':
        final changed = await Navigator.of(context).push<Set<String>>(
          MaterialPageRoute(builder: (_) => SettingsPage(machine: _machine)),
        );
        if (changed == null || changed.isEmpty) return;
        if (changed.contains('skin')) {
          final skin = await _loadSkin();
          if (mounted) setState(() => _skin = skin);
        }
        if (changed.contains('sim') || changed.contains('speed')) {
          if (await _confirm(
              changed.contains('sim') ? 'Restart to change the SIM?' : 'Restart to change the speed?',
              '${changed.contains('sim') ? 'The SIM card is read' : 'The speed is set'} only when the phone starts. Settings and drive C: are kept; '
              'the phone asks for the date and time again.')) {
            _image.value = null;
            _resetCounters();
            await _machine.restart(StartMode.keepFlash);
          }
        } else if (changed.contains('sd')) {
          await _machine.reinsertCard();
          _say(_machine.config.sdOn ? 'Memory card reinserted' : 'Memory card removed');
          await _checkFolder();
        }
      case 'card':
        await _machine.save();
        await _machine.reinsertCard();
        _say('Memory card reinserted (new files in the folder are on it)');
      case 'info':
        _showInfo();
    }
  }

  Future<bool> _confirm(String title, String body) async {
    final r = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        backgroundColor: _panel,
        title: Text(title),
        content: Text(body),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('OK')),
        ],
      ),
    );
    return r == true;
  }

  @override
  void dispose() {
    _timer?.cancel();
    _life.dispose();
    _fingers.dispose();
    _focus.dispose();
    calloc.free(_pixels);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final skin = _skin;
    return Scaffold(
      body: Focus(
        focusNode: _focus,
        autofocus: true,
        onKeyEvent: _onKey,
        child: SafeArea(
          child: Column(
            children: [
              _TopBar(status: _status, saving: _machine.saving, stats: _machine.config.statsOn, onMenu: _menu),
              Expanded(
                child: skin == null
                    ? const Center(child: CircularProgressIndicator())
                    : Padding(
                        padding: const EdgeInsets.fromLTRB(12, 4, 12, 12),
                        child: Center(
                          child: FittedBox(
                            child: _Phone(
                              skin: skin,
                              image: _image,
                              problem: _machine.problem,
                              fingers: _fingers,
                            ),
                          ),
                        ),
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// The keys on the phone's side; held as long as the finger is down (Voice wants a long press).
  void _showSideKeys() {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: _panel,
      showDragHandle: true,
      builder: (c) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceEvenly,
            children: [
              for (final (label, scan) in sideKeys)
                Listener(
                  onPointerDown: (_) => _down(0x20000000 | scan, scan),
                  onPointerUp: (_) => _up(0x20000000 | scan),
                  onPointerCancel: (_) => _up(0x20000000 | scan),
                  child: FilledButton.tonal(onPressed: () {}, child: Text(label)),
                ),
            ],
          ),
        ),
      ),
    ).whenComplete(() {
      for (final (_, scan) in sideKeys) {
        _up(0x20000000 | scan);
      }
    });
  }

  void _showInfo() {
    showDialog<void>(
      context: context,
      builder: (c) => AlertDialog(
        backgroundColor: _panel,
        title: const Text('Nokia E72 · hardware emulation'),
        content: SingleChildScrollView(
          child: Text(
            'The E72\'s own firmware starts as on the phone (about 100 s of phone time to the region question).\n\n'
            'Touch the keys. With a computer keyboard: letters and digits as on the E72, arrows, Return, '
            'Backspace, Space, Shift; F1/F2 soft keys, F3 Menu, F4 call, F5 end, Tab or F6 the middle key.\n\n'
            'The phone is saved when the app goes to the background and every 3 minutes; next time it goes on from there.\n\n'
            'On a real iPhone code cannot be translated as it runs (no JIT), so the phone is much slower.\n\n'
            'Last saved: ${_machine.lastSave?.toLocal().toString().substring(0, 19) ?? 'not yet'}\n'
            'Folder: ${_machine.dir}',
            style: const TextStyle(fontSize: 13, height: 1.4),
          ),
        ),
        actions: [TextButton(onPressed: () => Navigator.pop(c), child: const Text('Close'))],
      ),
    );
  }
}

class _TopBar extends StatelessWidget {
  /// The host's camera the E72 sees (MainActivity.kt): 0 none, 1 back, 2 front.
  static const channel = MethodChannel('e72/camera');
  static final camera = ValueNotifier<int>(0);
  final ValueNotifier<String> status;
  final bool saving, stats;
  final void Function(String) onMenu;
  const _TopBar({required this.status, required this.saving, required this.stats, required this.onMenu});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 4, 4),
      child: Row(
        children: [
          Container(
            width: 8,
            height: 8,
            decoration: BoxDecoration(color: Colors.transparent, shape: BoxShape.circle),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: ValueListenableBuilder<String>(
              valueListenable: status,
              builder: (_, s, _) => Text(
                saving ? 'Saving the phone…' : s,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12,
                  color: Colors.white.withValues(alpha: 0.75),
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ),
          ),
          ValueListenableBuilder<int>(
            valueListenable: camera,
            builder: (_, side, _) => side == 0
                ? const SizedBox.shrink()
                : IconButton(
                    tooltip: side == 1 ? 'Use the front camera' : 'Use the back camera',
                    onPressed: () => channel.invokeMethod('flip'),
                    icon: const Icon(Icons.flip_camera_android_outlined),
                  ),
          ),
          PopupMenuButton<String>(
            tooltip: 'Phone',
            icon: const Icon(Icons.more_vert, color: Colors.transparent),
            color: _panel,
            onSelected: onMenu,
            itemBuilder: (_) => [
              const PopupMenuItem(value: 'save', child: ListTile(leading: Icon(Icons.save_outlined), title: Text('Save now'))),
              const PopupMenuItem(value: 'restart', child: ListTile(leading: Icon(Icons.restart_alt), title: Text('Restart'))),
              const PopupMenuItem(value: 'fresh', child: ListTile(leading: Icon(Icons.phone_android), title: Text('New phone'))),
              const PopupMenuItem(value: 'card', child: ListTile(leading: Icon(Icons.sd_card_outlined), title: Text('Reinsert memory card'))),
              const PopupMenuItem(value: 'side', child: ListTile(leading: Icon(Icons.volume_up_outlined), title: Text('Side keys'))),
              const PopupMenuDivider(),
              PopupMenuItem(
                value: 'stats',
                child: Semantics(
                  checked: stats,
                  child: ListTile(
                    leading: const Icon(Icons.speed),
                    title: const Text('Show speed'),
                    trailing: Icon(stats ? Icons.check_box : Icons.check_box_outline_blank, color: stats ? _accent : null),
                  ),
                ),
              ),
              const PopupMenuItem(value: 'settings', child: ListTile(leading: Icon(Icons.tune), title: Text('Settings'))),
              const PopupMenuItem(value: 'info', child: ListTile(leading: Icon(Icons.info_outline), title: Text('About'))),
            ],
          ),
        ],
      ),
    );
  }
}

/// The phone at the skin's own size (FittedBox scales it): the picture, the panel in its screen, the key zones.
class _Phone extends StatelessWidget {
  final Skin skin;
  final ValueNotifier<ui.Image?> image;
  final String? problem;
  final Fingers fingers;
  const _Phone({required this.skin, required this.image, required this.problem, required this.fingers});

  @override
  Widget build(BuildContext context) {
    final s = skin.screen;
    return SizedBox(
      width: skin.size.width,
      height: skin.size.height,
      child: Stack(
        children: [
          if (skin.picture != null) Positioned.fill(child: Image.asset(skin.picture!, fit: BoxFit.fill)),
          Positioned.fromRect(
            rect: Rect.fromLTRB(s.left, s.top - 2, s.right, s.bottom + 2),
            child: ColoredBox(
              color: Colors.black,
              child: problem != null
                  ? Center(
                      child: Padding(
                        padding: const EdgeInsets.all(32),
                        child: Text(problem!,
                            textAlign: TextAlign.center,
                            style: const TextStyle(color: Colors.white70, fontSize: 22, height: 1.35)),
                      ),
                    )
                  : ValueListenableBuilder<ui.Image?>(
                      valueListenable: image,
                      builder: (_, img, _) => img == null
                          ? const _Booting()
                          : RawImage(image: img, fit: BoxFit.fill, filterQuality: FilterQuality.medium),
                    ),
            ),
          ),
          if (skin.picture == null)
            for (final z in skin.zones) Positioned.fromRect(rect: z.r, child: KeyFace(zone: z)),
          for (final z in skin.zones) KeyZone(zone: z, fingers: fingers),
        ],
      ),
    );
  }
}

class _Booting extends StatelessWidget {
  const _Booting();

  @override
  Widget build(BuildContext context) {
    return const Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(width: 48, height: 48, child: CircularProgressIndicator(strokeWidth: 4, color: _accent)),
          SizedBox(height: 24),
          Text('Starting the phone…', style: TextStyle(color: Colors.white70, fontSize: 26)),
        ],
      ),
    );
  }
}
