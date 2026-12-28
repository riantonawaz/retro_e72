// The machine's settings: the memory card (a folder made into a card), the SIM (operator, serial number, own number)
// and the sound. They take effect when the machine starts again (the page returns true when something changed).
import 'dart:io';
import 'dart:math';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'machine.dart';
import 'skin.dart';

/// Operators to choose from: MCC MNC, the name the SIM shows, the start of the ICCID (89 + country code + issuer).
const operators = <(String, String, String)>[
  ('45204', 'Viettel', '898404'),
  ('45202', 'Vinaphone', '898402'),
  ('45201', 'MobiFone', '898401'),
  ('45205', 'Vietnamobile', '898405'),
  ('45207', 'Gmobile', '898407'),
  ('23410', 'O2 - UK', '894411'),
  ('26201', 'Telekom.de', '894901'),
  ('310410', 'AT&T', '890141'),
  ('46000', 'China Mobile', '898600'),
  ('44010', 'NTT DOCOMO', '898110'),
];

/// The last digit of an ICCID: Luhn over the others.
String luhn(String digits) {
  var sum = 0;
  for (var i = 0; i < digits.length; i++) {
    var d = int.parse(digits[digits.length - 1 - i]);
    if (i % 2 == 0) {
      d *= 2;
      if (d > 9) d -= 9;
    }
    sum += d;
  }
  return '${(10 - sum % 10) % 10}';
}

class SettingsPage extends StatefulWidget {
  final Machine machine;
  const SettingsPage({super.key, required this.machine});

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  late final MachineConfig c = widget.machine.config;
  late final _iccid = TextEditingController(text: c.simIccid);
  late final _imsi = TextEditingController(text: c.simImsi);
  late final _number = TextEditingController(text: c.simNumber);
  late final _name = TextEditingController(text: c.simName);
  late final String _sdBefore, _simBefore;
  late final List<String> _left = widget.machine.cardLeftOut();
  late final bool _skinBefore, _fastBefore;

  @override
  void initState() {
    super.initState();
    _skinBefore = c.skinOn;
    _fastBefore = c.fast;
    _sdBefore = _sd();   // here, not where declared: a late initializer would run only when the page is left
    _simBefore = _sim();
  }

  String _sd() => '${c.sdOn} ${c.sdFolder}';
  String _sim() => '${c.simOn} ${c.simOperator} ${c.simName} ${c.simIccid} ${c.simImsi} ${c.simNumber}';

  void _newSim() {
    final r = Random();
    final op = operators.firstWhere((o) => o.$1 == c.simOperator, orElse: () => operators.first);
    var body = op.$3;
    while (body.length < 18) {
      body += '${r.nextInt(10)}';
    }
    _iccid.text = body + luhn(body);
    var msin = '';
    while (op.$1.length + msin.length < 15) {
      msin += '${r.nextInt(10)}';
    }
    _imsi.text = op.$1 + msin;
  }

  void _pickOperator(String mccMnc) {
    final op = operators.firstWhere((o) => o.$1 == mccMnc);
    setState(() {
      c.simOperator = mccMnc;
      _name.text = op.$2;
      _newSim();
    });
  }

  Future<void> _pickFolder() async {
    try {
      final d = await Machine.pickFolder();
      if (d != null && mounted) setState(() => c.sdFolder = d);
    } on PlatformException catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message ?? e.code)));
    }
  }

  /// What changed: {'skin'} (drawn anew), {'sd'} (the card is put in again), {'sim'} and {'speed'} (the machine starts again), or none.
  Set<String> _save() {
    c.simIccid = _iccid.text.trim();
    c.simImsi = _imsi.text.trim();
    c.simNumber = _number.text.trim();
    c.simName = _name.text.trim();
    widget.machine.saveConfig();
    return {if (c.skinOn != _skinBefore) 'skin', if (_sd() != _sdBefore) 'sd', if (_sim() != _simBefore) 'sim', if (c.fast != _fastBefore) 'speed'};
  }

  @override
  Widget build(BuildContext context) {
    final ios = Platform.isIOS;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) Navigator.of(context).pop(_save());
      },
      child: Scaffold(
        appBar: AppBar(title: const Text('Settings')),
        body: ListView(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
          children: [
            if (skinPictureThere) ...[
              const _Section('Look'),
              SkinChoice(skinOn: c.skinOn, onChanged: (v) => setState(() => c.skinOn = v)),
            ],
            _Section('Memory card (drive E:)'),
            SwitchListTile(
              title: const Text('Memory card inserted'),
              subtitle: const Text('A 1 GB FAT32 SD card made from a folder'),
              value: c.sdOn,
              onChanged: (v) => setState(() => c.sdOn = v),
            ),
            ListTile(
              title: const Text('Folder'),
              subtitle: Text(
                ios
                    ? 'Files app → On My iPhone → E72 App → Memory card\n${widget.machine.sdFolder}'
                    : folderLabel(widget.machine.sdFolder),
              ),
              isThreeLine: ios,
              trailing: ios ? null : TextButton(onPressed: _pickFolder, child: const Text('Choose')),
            ),
            if (!ios && c.sdFolder.isNotEmpty)
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton(
                  onPressed: () => setState(() => c.sdFolder = ''),
                  child: const Text('Use the app\'s folder'),
                ),
              ),
            if (c.sdOn && _sd() == _sdBefore && widget.machine.cardProblem != null)
              _Note('The folder cannot be used: ${widget.machine.cardProblem} The phone goes on with the card as it last was. Choose the folder again.')
            else if (c.sdOn && _sd() == _sdBefore && _left.isNotEmpty)
              _Note('Not on the card: ${_left.take(5).join(', ')}${_left.length > 5 ? ' and ${_left.length - 5} more' : ''}. '
                  'There is no room for them on the 1 GB card, or it cannot have their name. They stay in the folder.'),
            if (c.sdFolder.isNotEmpty)
              const _Note('The phone keeps files of its own in folders like Private, Images, Videos and Sounds. Folders with these names that are already '
                  'there are used together with it. A file deleted on the phone is deleted in the folder too: a folder just for the phone is best.'),
            const _Note('Files added, changed or deleted in the folder reach the card after a few seconds: the phone sees the card taken out and '
                'put in again, while it is not using it. What the phone writes on the card is copied to the folder each time the phone is saved. '
                'A file changed on both sides is kept twice: the phone\'s copy has "(E72)" in its name.'),
            _Section('SIM'),
            SwitchListTile(
              title: const Text('SIM card inserted'),
              value: c.simOn,
              onChanged: (v) => setState(() => c.simOn = v),
            ),
            ListTile(
              title: const Text('Operator'),
              trailing: DropdownButton<String>(
                value: operators.any((o) => o.$1 == c.simOperator) ? c.simOperator : null,
                hint: Text(c.simOperator),
                items: [for (final o in operators) DropdownMenuItem(value: o.$1, child: Text('${o.$2} (${o.$1})'))],
                onChanged: c.simOn ? (v) => _pickOperator(v!) : null,
              ),
            ),
            _Field('Name shown on the phone (SPN)', _name, enabled: c.simOn),
            _Field('SIM serial number (ICCID)', _iccid, enabled: c.simOn, digits: true),
            _Field('IMSI', _imsi, enabled: c.simOn, digits: true),
            _Field('Phone number', _number, enabled: c.simOn, phone: true),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                onPressed: c.simOn ? () => setState(_newSim) : null,
                icon: const Icon(Icons.casino_outlined),
                label: const Text('Make a new ICCID and IMSI'),
              ),
            ),
            const _Note('The virtual SIM answers like a real one (ICCID, IMSI, operator, number); contacts and messages '
                'stored on it are kept. The phone restarts when the SIM changes; the first time it may ask whether to stay in offline mode: '
                'answer No. The 3.5G network is simulated: the operator shows on the home screen, but calls and messages never leave the app; '
                'the Internet works through it, and through the WLAN "RetroJar", over this device\'s own connection.'),
            if (canRunFast) ...[
              const _Section('Speed'),
              SpeedChoice(fast: c.fast, onChanged: (v) => setState(() => c.fast = v)),
              const _Note('Changing it restarts the phone.'),
            ],
            _Section('Sound'),
            SwitchListTile(
              title: const Text('Play sound'),
              subtitle: const Text('Startup tune, ringtones, games'),
              value: c.soundOn,
              onChanged: (v) => setState(() => c.soundOn = v),
            ),
          ],
        ),
      ),
    );
  }
}

/// How fast the phone's processor runs (the first-start page and the settings).
class SpeedChoice extends StatelessWidget {
  final bool fast;
  final ValueChanged<bool>? onChanged;
  const SpeedChoice({super.key, required this.fast, required this.onChanged});

  @override
  Widget build(BuildContext context) => RadioGroup<bool>(
        groupValue: fast,
        onChanged: (v) => onChanged?.call(v ?? false),
        child: Column(children: [
          for (final (v, title, text) in const [
            (false, 'Like the E72', 'The speed of the real phone. Games run as they should.'),
            (true, 'Fastest', 'Up to twice as fast on a strong device: apps open sooner. Some games may run too fast, and it uses more battery.'),
          ])
            RadioListTile<bool>(value: v, enabled: onChanged != null, contentPadding: EdgeInsets.zero, title: Text(title), subtitle: Text(text)),
        ]),
      );
}

class _Section extends StatelessWidget {
  final String text;
  const _Section(this.text);

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(4, 24, 4, 4),
        child: Text(text, style: TextStyle(fontWeight: FontWeight.w600, color: Theme.of(context).colorScheme.primary)),
      );
}

class _Note extends StatelessWidget {
  final String text;
  const _Note(this.text);

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
        child: Text(text, style: TextStyle(fontSize: 12, color: Colors.white.withValues(alpha: 0.55))),
      );
}

class _Field extends StatelessWidget {
  final String label;
  final TextEditingController controller;
  final bool enabled, digits, phone;
  const _Field(this.label, this.controller, {this.enabled = true, this.digits = false, this.phone = false});

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
        child: TextField(
          controller: controller,
          enabled: enabled,
          keyboardType: digits || phone ? TextInputType.phone : TextInputType.text,
          inputFormatters: digits ? [FilteringTextInputFormatter.digitsOnly] : null,
          decoration: InputDecoration(labelText: label, border: const OutlineInputBorder()),
        ),
      );
}
