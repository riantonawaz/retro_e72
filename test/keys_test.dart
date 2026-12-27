// What the keys send: Fn gives the characters printed on the E72's keys (keys.dart), as long as the phone has Fn on.
import 'package:e72_app/keys.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const fn = 0x19, k = 0x4b, dash = 0x45;

  test('Fn held', () {
    final s = FnState();
    expect([s.down(k), s.down(fn), s.down(k), s.down(0x7e), s.down(0x194b), s.down(0x1951), s.down(0x31)], [k, fn, dash, 0x7a, 0x82, 0x7d, 0x31]);
    s.up(fn);
    expect(s.down(k), k);
  });

  test('Fn tapped: one key; twice: until the third tap', () {
    final s = FnState();
    void tap() {
      s.down(fn);
      s.up(fn);
    }

    tap();
    expect([s.down(k), s.down(k)], [dash, k]);
    tap();
    tap();
    expect([s.down(k), s.down(k)], [dash, dash]);
    tap();
    expect(s.down(k), k);
  });

  test('the keys on the side are in neither look', () {
    for (final (_, scan) in sideKeys) {
      expect(zoneScan.values.contains(scan), isFalse);
    }
  });
}
