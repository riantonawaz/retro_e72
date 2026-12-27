// The E72's keys: the skin's zones (assets/e72.json, measured by tool/skin/skin_e72.py) to the scan codes of the
// keypad matrix. Letters are their capitals, the digit keys (R T Y / F G H / V B N / M)
// send the digit's code, * is on U and # on J, as on the phone.
import 'package:flutter/services.dart';

/// The key to press first of a two-key scan (0x194b: Fn, then K), or 0 for a plain one.
int comboFn(int scan) => scan >> 8;

const Map<String, int> zoneScan = {
  'lsk': 0xa4, 'rsk': 0xa5, 'call': 0xc4, 'end': 0xc5,
  'up': 0x10, 'down': 0x11, 'left': 0x0e, 'right': 0x0f, 'ok': 0xa7,
  'home': 0xb4, 'calendar': 0xec, 'contacts': 0xe8, 'mail': 0xe4, // home opens the Menu
  'char:q': 0x51, 'char:w': 0x57, 'char:e': 0x45, 'char:r': 0x31, 'char:t': 0x32, 'char:y': 0x33,
  'char:u': 0x2a, 'char:i': 0x49, 'char:o': 0x4f, 'char:p': 0x50,
  'char:a': 0x41, 'char:s': 0x53, 'char:d': 0x44, 'char:f': 0x34, 'char:g': 0x35, 'char:h': 0x36,
  'char:j': 0x7f, 'char:k': 0x4b, 'char:l': 0x4c, 'backspace': 0x01,
  'char:z': 0x5a, 'char:x': 0x58, 'char:c': 0x43, 'char:v': 0x37, 'char:b': 0x38, 'char:n': 0x39,
  'char:m': 0x30, 'char:,': 0x7d, 'char:.': 0x7e, 'enter': 0x03,   // by what the ROM types
  'char:@': 0x81, "char:'": 0x79,
  'fn': 0x19, 'sym': 0x18, 'shift': 0x12, 'space': 0x05,   // 19 then 35 types '5', 18 opens "Select symbol"
  'ctrl': 0x17, // 17 held, then A selects all
  // The ROM's key map is the Arabic E72's: no key of its own gives ? or !, there they are Fn+K and Fn+Q. The two keys
  // of the picture press that: Fn's code in the high byte ([comboFn]).
  'char:?': 0x194b, 'char:!': 0x1951,
};

/// With Fn, the characters printed on these keys where the ROM's map has others: the code that types them once Fn is on
/// (K: -, full stop: :, ?: (, !: )). The ; and & of the picture have no key in the ROM's map: Sym gives them.
const fnScan = <int, int>{0x4b: 0x45, 0x7e: 0x7a, 0x194b: 0x82, 0x1951: 0x7d};

/// Whether Fn is on, as the phone has it: while it is held, for one key after a tap, and after two taps until the third.
class FnState {
  bool _held = false, _used = false;
  int _taps = 0;
  bool get on => _held || _taps > 0;

  /// A key goes down: what it sends.
  int down(int scan) {
    if (scan == zoneScan['fn']) {
      _held = true;
      _used = false;
      return scan;
    }
    final to = on ? fnScan[scan] ?? scan : scan;
    if (_held) _used = true;
    if (_taps == 1) _taps = 0;
    return to;
  }

  void up(int scan) {
    if (scan != zoneScan['fn']) return;
    _held = false;
    _taps = _used ? 0 : (_taps + 1) % 3;
  }
}

/// The keys on the phone's side, which neither look shows: (name, scan code).
const sideKeys = <(String, int)>[('Volume up', 0xa2), ('Volume down', 0xa3), ('Voice', 0xf2)];

/// The Mac's keyboard in the simulator (or a keyboard on an iPad): letters and digits as on the E72, arrows,
/// Return, Backspace, Space, Shift; F1 / F2 soft keys, F3 Menu, F4 call, F5 end, F6 or Tab the middle key.
int? hardwareScan(LogicalKeyboardKey k) {
  final special = <LogicalKeyboardKey, int>{
    LogicalKeyboardKey.arrowUp: 0x10, LogicalKeyboardKey.arrowDown: 0x11,
    LogicalKeyboardKey.arrowLeft: 0x0e, LogicalKeyboardKey.arrowRight: 0x0f,
    LogicalKeyboardKey.enter: 0x03, LogicalKeyboardKey.numpadEnter: 0xa7,
    LogicalKeyboardKey.backspace: 0x01, LogicalKeyboardKey.space: 0x05,
    LogicalKeyboardKey.shiftLeft: 0x12, LogicalKeyboardKey.shiftRight: 0x12,
    LogicalKeyboardKey.f1: 0xa4, LogicalKeyboardKey.f2: 0xa5, LogicalKeyboardKey.f3: 0xb4,
    LogicalKeyboardKey.f4: 0xc4, LogicalKeyboardKey.f5: 0xc5, LogicalKeyboardKey.f6: 0xa7,
    LogicalKeyboardKey.tab: 0xa7, LogicalKeyboardKey.home: 0xb4,
    LogicalKeyboardKey.comma: 0x7d, LogicalKeyboardKey.period: 0x7e, LogicalKeyboardKey.quoteSingle: 0x79,
  };
  final s = special[k];
  if (s != null) return s;
  final label = k.keyLabel;
  if (label.length != 1) return null;
  final c = label.toLowerCase();
  if (RegExp(r'^[a-z]$').hasMatch(c)) return zoneScan['char:$c'];
  const digits = {'0': 0x30, '1': 0x31, '2': 0x32, '3': 0x33, '4': 0x34, '5': 0x35, '6': 0x36,
      '7': 0x37, '8': 0x38, '9': 0x39, '*': 0x2a, '#': 0x7f};
  return digits[c];
}
