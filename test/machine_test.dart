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
}
