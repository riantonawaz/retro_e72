// A key whose finger's lifting was never told is let go: by the next touch of that finger, or by clear().
import 'package:e72_app/fingers.dart';
import 'package:e72_app/skin.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final zones = {for (final z in Skin.plain().zones) z.name: z};
  final r = zones['char:r']!, g = zones['char:g']!, a = zones['char:a']!;
  late List<String> log;
  late Fingers f;
  setUp(() {
    log = [];
    f = Fingers()
      ..onDown = ((id, scan) => log.add('+$id'))
      ..onUp = ((id) => log.add('-$id'));
  });

  test('two fingers, lifted in any order', () {
    f.down(const PointerDownEvent(pointer: 1, device: 0), r);
    f.down(const PointerDownEvent(pointer: 2, device: 1), g);
    expect([f.pressed(r), f.pressed(g), f.pressed(a)], [true, true, false]);
    f.up(1);
    f.down(const PointerDownEvent(pointer: 3, device: 0), a);
    expect([f.pressed(r), f.pressed(g), f.pressed(a)], [false, true, true]);
    f.up(2);
    f.up(3);
    f.up(3);
    expect(log, ['+1', '+2', '-1', '+3', '-2', '-3']);
  });

  test('a lost lifting', () {
    f.down(const PointerDownEvent(pointer: 1, device: 0), r);
    f.down(const PointerDownEvent(pointer: 2, device: 1), g);
    f.down(const PointerDownEvent(pointer: 3, device: 0), a);
    expect(f.pressed(r), isFalse);
    f.clear();
    expect([f.pressed(g), f.pressed(a)], [false, false]);
    expect(log, ['+1', '+2', '-1', '+3', '-2', '-3']);
  });
}
