// What the phone looks like in the app: the E72's picture with its key zones (assets/e72.json), or no skin: a large screen over plain keys, laid out as on the E72.
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'keys.dart';

const skinPicture = 'assets/e72_cutout.png';

/// Whether the app was built with that picture: without it there is only the plain look.
bool skinPictureThere = false;
Future<void> lookForSkinPicture() async {
  try {
    await rootBundle.load(skinPicture);
    skinPictureThere = true;
  } catch (_) {}
}

/// A key zone: its box in skin pixels and the corner radius (a fraction of the smaller side). Without a skin the key
/// is drawn: [label] or [icon], and [fn] above it (what the key gives with Fn).
class Zone {
  final String name;
  final Rect r;
  final double rad;
  final int scan;
  final String label, fn;
  final IconData? icon;
  final Color? tint;
  const Zone(this.name, this.r, this.rad, this.scan, {this.label = '', this.fn = '', this.icon, this.tint});
}

class Skin {
  final String? picture; // null: no skin, the keys are drawn
  final Size size;
  final Rect screen;
  final List<Zone> zones;
  const Skin(this.picture, this.size, this.screen, this.zones);

  static Future<Skin> load() async {
    final j = jsonDecode(await rootBundle.loadString('assets/e72.json')) as Map<String, dynamic>;
    final s = (j['screen'] as List).cast<num>().map((v) => v.toDouble()).toList();
    final zones = <Zone>[];
    for (final z in (j['zones'] as List).cast<Map<String, dynamic>>()) {
      final scan = zoneScan[z['k']];
      if (scan == null) continue;
      final r = (z['r'] as List).cast<num>().map((v) => v.toDouble()).toList();
      zones.add(Zone(z['k'] as String, Rect.fromLTRB(r[0], r[1], r[2], r[3]), ((z['rad'] as num?) ?? 0.18).toDouble(), scan));
    }
    return Skin(skinPicture, Size((j['w'] as num).toDouble(), (j['h'] as num).toDouble()),
        Rect.fromLTRB(s[0], s[1], s[2], s[3]), zones);
  }

  /// No skin: the screen as wide as the page, under it the keys around the navigation key and four rows of ten.
  static Skin plain() {
    const w = 800.0, top = 624.0, rowH = 92.0, keysTop = top + 3 * rowH + 16, keyH = 132.0, gap = 8.0;
    final zones = <Zone>[];
    void add(String name, double l, double t, double kw, double kh,
        {String label = '', String fn = '', IconData? icon, Color? tint, double rad = 0.18}) {
      zones.add(Zone(name, Rect.fromLTWH(l + gap / 2, t + gap / 2, kw - gap, kh - gap), rad, zoneScan[name]!,
          label: label, fn: fn, icon: icon, tint: tint));
    }

    add('lsk', 0, top, 260, rowH, icon: Icons.remove);
    add('rsk', w - 260, top, 260, rowH, icon: Icons.remove);
    add('home', 0, top + rowH, 130, rowH, icon: Icons.home_outlined);
    add('calendar', 130, top + rowH, 130, rowH, icon: Icons.calendar_month_outlined);
    add('contacts', w - 260, top + rowH, 130, rowH, icon: Icons.contacts_outlined);
    add('mail', w - 130, top + rowH, 130, rowH, icon: Icons.mail_outline);
    add('call', 0, top + 2 * rowH, 260, rowH, icon: Icons.call, tint: const Color(0xff63c07a));
    add('end', w - 260, top + 2 * rowH, 260, rowH, icon: Icons.call_end, tint: const Color(0xffe5736b));
    // the navigation key: a large OK, the four arrows along its sides
    const ok = 136.0, side = (280 - ok) / 2, nx = 260 + side, ah = (3 * rowH - ok) / 2, ny = top + ah;
    add('up', nx, top, ok, ah, icon: Icons.keyboard_arrow_up);
    add('left', 260, ny, side, ok, icon: Icons.keyboard_arrow_left);
    add('ok', nx, ny, ok, ok, label: 'OK', rad: 0.3);
    add('right', nx + ok, ny, side, ok, icon: Icons.keyboard_arrow_right);
    add('down', nx, ny + ok, ok, ah, icon: Icons.keyboard_arrow_down);

    const rows = ['qwertyuiop', 'asdfghjkl', 'zxcvbnm,.'];
    // what they give with Fn (fnScan in keys.dart)
    const fn = {'q': '!', 'w': '"', 'e': '-', 'r': '1', 't': '2', 'y': '3', 'u': '*', 'i': '+', 'o': '=',
        'f': '4', 'g': '5', 'h': '6', 'j': '#', 'k': '-', 'v': '7', 'b': '8', 'n': '9', 'm': '0', ',': ')', '.': ':'};
    const kw = w / 10;
    for (var y = 0; y < rows.length; y++) {
      for (var x = 0; x < rows[y].length; x++) {
        final c = rows[y][x];
        add('char:$c', x * kw, keysTop + y * keyH, kw, keyH, label: c.toUpperCase(), fn: fn[c] ?? '');
      }
    }
    add('backspace', 9 * kw, keysTop + keyH, kw, keyH, icon: Icons.backspace_outlined);
    add('enter', 9 * kw, keysTop + 2 * keyH, kw, keyH, icon: Icons.keyboard_return);
    const last = keysTop + 3 * keyH;
    add('fn', 0, last, kw, keyH, label: 'Fn');
    add('shift', kw, last, kw, keyH, icon: Icons.keyboard_capslock);
    add('sym', 2 * kw, last, kw, keyH, label: 'Sym');
    add('char:@', 3 * kw, last, kw, keyH, label: '@', fn: '/');
    add('space', 4 * kw, last, 2 * kw, keyH, icon: Icons.space_bar);
    add('char:?', 6 * kw, last, kw, keyH, label: '?', fn: '(');
    add('char:!', 7 * kw, last, kw, keyH, label: '!', fn: ')');
    add("char:'", 8 * kw, last, kw, keyH, label: "'");
    add('ctrl', 9 * kw, last, kw, keyH, label: 'Ctrl');
    return Skin(null, const Size(w, last + keyH), const Rect.fromLTWH(0, 0, w, 600), zones);
  }
}

/// The two looks to choose from, side by side (the first-start page and the settings).
class SkinChoice extends StatelessWidget {
  final bool skinOn;
  final ValueChanged<bool>? onChanged;
  const SkinChoice({super.key, required this.skinOn, required this.onChanged});

  @override
  Widget build(BuildContext context) => Row(children: [
        Expanded(child: _card(context, true, 'E72 picture', Image.asset(skinPicture, fit: BoxFit.contain))),
        const SizedBox(width: 12),
        Expanded(child: _card(context, false, 'Plain keys', FittedBox(child: _plainPreview()))),
      ]);

  Widget _card(BuildContext context, bool value, String title, Widget picture) {
    final scheme = Theme.of(context).colorScheme;
    final on = skinOn == value;
    return Semantics(
      button: true,
      selected: on,
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onChanged == null ? null : () => onChanged!(value),
        child: Container(
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: on ? scheme.primary : scheme.outlineVariant, width: on ? 2 : 1),
          ),
          child: Column(children: [
            SizedBox(height: 150, child: ExcludeSemantics(child: picture)),
            const SizedBox(height: 8),
            Row(mainAxisAlignment: MainAxisAlignment.center, children: [
              Icon(on ? Icons.radio_button_checked : Icons.radio_button_off, size: 18, color: on ? scheme.primary : null),
              const SizedBox(width: 6),
              Flexible(child: Text(title, style: const TextStyle(fontSize: 13))),
            ]),
          ]),
        ),
      ),
    );
  }

  static Widget _plainPreview() {
    final s = Skin.plain();
    return SizedBox(
      width: s.size.width,
      height: s.size.height,
      child: Stack(children: [
        Positioned.fromRect(rect: s.screen, child: const ColoredBox(color: Colors.black)),
        for (final z in s.zones) Positioned.fromRect(rect: z.r, child: KeyFace(zone: z)),
      ]),
    );
  }
}

/// A key without a skin.
class KeyFace extends StatelessWidget {
  final Zone zone;
  const KeyFace({super.key, required this.zone});

  @override
  Widget build(BuildContext context) {
    final z = zone;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: const Color(0xff2a2d34),
        borderRadius: BorderRadius.circular(z.rad * z.r.shortestSide),
      ),
      child: Stack(children: [
        Center(
          child: z.icon != null
              ? Icon(z.icon, size: 40, color: z.tint ?? Colors.white)
              : Text(z.label,
                  maxLines: 1,
                  softWrap: false,
                  style: TextStyle(fontSize: z.label.length > 2 && z.r.width < 100 ? 26 : 34, color: Colors.white)),
        ),
        if (z.fn.isNotEmpty)
          Positioned(top: 6, right: 10, child: Text(z.fn, style: const TextStyle(fontSize: 26, color: Color(0xff7fd1b9)))),
      ]),
    );
  }
}
