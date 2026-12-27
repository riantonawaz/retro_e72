// The picture and the plain keys have the same keys, and every key of assets/e72.json sends something.
import 'dart:convert';

import 'package:e72_app/skin.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('no key is missing', () async {
    final j = jsonDecode(await rootBundle.loadString('assets/e72.json')) as Map<String, dynamic>;
    final keys = {for (final z in j['zones'] as List) (z as Map)['k'] as String};
    final skin = await Skin.load(), plain = Skin.plain();
    expect(keys.length, 52);
    expect({for (final z in skin.zones) z.name}, keys);
    expect({for (final z in plain.zones) z.name}, keys);
  });

  test('the plain keys do not overlap and stay on the page', () {
    final s = Skin.plain();
    for (final a in s.zones) {
      expect(a.r.left >= 0 && a.r.right <= s.size.width && a.r.bottom <= s.size.height && a.r.top >= s.screen.bottom, isTrue,
          reason: a.name);
      for (final b in s.zones) {
        if (a.name != b.name) expect(a.r.overlaps(b.r), isFalse, reason: '${a.name} ${b.name}');
      }
    }
  });
}
