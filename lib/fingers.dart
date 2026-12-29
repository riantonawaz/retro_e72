// The fingers on the phone's keys. One list says which keys are down, for the machine and for the light on the key, so
// the two cannot differ; and a finger whose lifting was never told (two sources of touches at once, seen on a Samsung
// M20) is let go by the next touch of the same finger, or when the system says that no finger is left.
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'skin.dart';

class Fingers extends ChangeNotifier {
  void Function(int id, int scan) onDown = (_, _) {};
  void Function(int id) onUp = (_) {};
  final _on = <int, (int, Zone)>{}; // pointer -> the finger's number (PointerEvent.device), the key

  bool pressed(Zone z) => _on.values.any((f) => f.$2.name == z.name);

  void down(PointerDownEvent e, Zone z) {
    for (final p in [for (final f in _on.entries) if (f.value.$1 == e.device) f.key]) {
      up(p);
    }
    _on[e.pointer] = (e.device, z);
    onDown(e.pointer, z.scan);
    HapticFeedback.lightImpact(); // getar saat tombol tertekan
    notifyListeners();
  }

  /// A finger that slides: the key under it is pressed, the one it left is let go.
  void move(PointerMoveEvent e, Zone? z, Offset at) {
    final now = _on[e.pointer]?.$2;
    // a small margin, so that a finger on the edge does not flicker between two keys
    if (now != null && now.r.inflate(6).contains(at)) return;
    if (now == null && z == null) return;
    up(e.pointer);
    if (z != null) {
      _on[e.pointer] = (e.device, z);
      onDown(e.pointer, z.scan);
      HapticFeedback.lightImpact(); // getar saat tombol tertekan
      notifyListeners();
    }
  }

  void up(int pointer) {
    if (_on.remove(pointer) == null) return;
    onUp(pointer);
    notifyListeners();
  }

  void clear() => _on.keys.toList().forEach(up);
}

/// The touch zone of a key, lit while a finger is on it.
class KeyZone extends StatelessWidget {
  final Zone zone;
  final Fingers fingers;
  const KeyZone({super.key, required this.zone, required this.fingers});

  static Zone? _under(PointerEvent e) {
    final hit = HitTestResult();
    WidgetsBinding.instance.hitTestInView(hit, e.position, e.viewId);
    for (final h in hit.path) {
      final t = h.target;
      if (t is RenderMetaData && t.metaData is Zone) return t.metaData as Zone;
    }
    return null;
  }

  @override
  Widget build(BuildContext context) => Positioned.fromRect(
        rect: zone.r,
        child: MetaData(
          metaData: zone,
          child: Listener(
          behavior: HitTestBehavior.opaque,
          onPointerDown: (e) => fingers.down(e, zone),
          onPointerMove: (e) => fingers.move(e, _under(e), zone.r.topLeft + e.localPosition),
          onPointerUp: (e) => fingers.up(e.pointer),
          onPointerCancel: (e) => fingers.up(e.pointer),
          child: ListenableBuilder(
            listenable: fingers,
            builder: (_, _) => AnimatedContainer(
              duration: const Duration(milliseconds: 60),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(zone.rad * zone.r.shortestSide),
                color: fingers.pressed(zone) ? const Color(0x47ffffff) : const Color(0x00ffffff),
              ),
            ),
          ),
          ),
        ),
      );
}
