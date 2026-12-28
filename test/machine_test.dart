// The machine as it is the first time: a SIM and a memory card.
import 'package:e72_app/machine.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('a SIM and a card from the start', () {
    final c = MachineConfig();
    expect([c.simOn, c.sdOn], [true, true]);
    expect(c.simArgs.first, '--sim');
  });

  test('what was chosen before stays', () {
    final c = MachineConfig.fromJson({'simOn': false, 'sdOn': false});
    expect([c.simOn, c.sdOn], [false, false]);
  });

  test('the speed line is there until it is switched off, and stays off', () {
    final c = MachineConfig.fromJson({});
    expect(c.statsOn, true);
    c.statsOn = false;
    expect(MachineConfig.fromJson(c.toJson()).statsOn, false);
  });

  test('the speed is the only argument that changes', () {
    const a = ['fw', '--dsp-answer', '--cpu', '10', '--camera'];
    expect(withSpeed(a, true), ['fw', '--dsp-answer', '--cpu', '20', '--camera']);
    expect(withSpeed(a, false), a);
    expect(withSpeed(['fw'], true), ['fw', '--cpu', '20']);
    expect(MachineConfig().fast, false);
  });

  test('a picked folder is named as people know it', () {
    const base = 'content://com.android.externalstorage.documents/tree/';
    expect(folderLabel('${base}primary%3AGames%2FE72'), 'Internal storage/Games/E72');
    expect(folderLabel('${base}1A2B-3C4D%3AMusic'), 'SD card 1A2B-3C4D/Music');
    expect(folderLabel('/data/x/Memory card'), '/data/x/Memory card');
  });
}
