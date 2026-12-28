// The first start: before the phone itself, the app asks for the memory card's folder and gets the ROM (a package
// downloaded from a link, or a zip already on the device). "Start" is enabled once
// both are there; the look (the phone's picture or plain keys) can be chosen too; after it the app opens on the phone itself (config.setupDone).
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'machine.dart';
import 'settings.dart' show SpeedChoice;
import 'skin.dart';

class SetupPage extends StatefulWidget {
  final Machine machine;
  final VoidCallback onDone;
  const SetupPage({super.key, required this.machine, required this.onDone});

  @override
  State<SetupPage> createState() => _SetupPageState();
}

class _SetupPageState extends State<SetupPage> {
  Machine get m => widget.machine;
  late final _url = TextEditingController(text: m.config.romUrl);
  bool _busy = false;
  double? _progress; // 0..1, or null while the size is not known
  String? _busyText, _error;

  bool get _ios => Platform.isIOS;
  bool get _sdOk => _ios || m.config.sdChosen;
  bool get _romOk => m.romReady;

  Future<void> _pickFolder() async {
    final String? d;
    try {
      d = await Machine.pickFolder();
    } on PlatformException catch (e) {
      setState(() => _error = e.message);
      return;
    }
    if (d == null || !mounted) return;
    final picked = d;
    _keep(() {
      m.config.sdFolder = picked;
      m.config.sdChosen = true;
    });
  }

  /// Changes the settings and writes them; a failure (the folder not writable) is shown, the change undone.
  void _keep(void Function() change) {
    final before = m.config.toJson();
    setState(() {
      change();
      _error = null;
    });
    try {
      m.makeFolder();
      m.saveConfig();
    } catch (e) {
      setState(() {
        m.config = MachineConfig.fromJson(before);
        _error = 'Could not write: $e';
      });
    }
  }

  void _appFolder() => _keep(() {
        m.config.sdFolder = '';
        m.config.sdChosen = true;
      });

  Future<void> _run(String what, Future<void> Function() job) async {
    setState(() {
      _busy = true;
      _busyText = what;
      _progress = null;
      _error = null;
    });
    try {
      await job();
    } catch (e) {
      _error = '$e';
    }
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _download() async {
    final url = _url.text.trim();
    if (!(url.startsWith('http://') || url.startsWith('https://'))) {
      setState(() => _error = 'Enter an http:// or https:// link to the ROM package (.zip)');
      return;
    }
    FocusScope.of(context).unfocus();
    await _run('Downloading the ROM…', () {
      m.config.romUrl = url;
      m.saveConfig();
      return m.downloadRom(url, (got, total) {
          if (!mounted) return;
          setState(() {
            _progress = total > 0 ? got / total : null;
            _busyText = total > 0
                ? 'Downloading the ROM… ${_mb(got)} / ${_mb(total)}'
                : 'Downloading the ROM… ${_mb(got)}';
            if (total > 0 && got >= total) _busyText = 'Unpacking…';
          });
        });
    });
  }

  Future<void> _pickZip() async {
    final r = await FilePicker.pickFiles(dialogTitle: 'ROM package (.zip)', type: FileType.any);
    final path = r.isEmpty ? null : r.single.path;
    if (path == null) return;
    await _run('Unpacking…', () => m.importRom(path));
  }

  static String _mb(int b) => '${(b / (1 << 20)).toStringAsFixed(0)} MB';

  void _start() {
    _keep(() => m.config.setupDone = true);
    if (m.config.setupDone) widget.onDone();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(title: const Text('Nokia E72 setup')),
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
                children: [
                  const Text('Before the phone starts for the first time, choose a folder for its memory card and get the E72 ROM.',
                      style: TextStyle(height: 1.4)),
                  _Step(
                    n: 1,
                    done: _sdOk,
                    title: 'Memory card folder (drive E:)',
                    children: [
                      Text(
                        _ios
                            ? 'Files app → On My iPhone → E72 App → Memory card'
                            : m.config.sdChosen
                                ? folderLabel(m.sdFolder)
                                : 'Not chosen yet. A 1 GB FAT32 SD card is made from this folder: its files are copied to the card, '
                                    'and what the phone writes on the card is copied back.',
                        style: TextStyle(fontSize: 13, color: Colors.white.withValues(alpha: 0.7)),
                      ),
                      if (!_ios)
                        Wrap(spacing: 8, children: [
                          FilledButton.tonalIcon(
                            onPressed: _busy ? null : _pickFolder,
                            icon: const Icon(Icons.folder_open),
                            label: const Text('Choose folder'),
                          ),
                          TextButton(onPressed: _busy ? null : _appFolder, child: const Text('Use the app\'s folder')),
                        ]),
                    ],
                  ),
                  _Step(
                    n: 2,
                    done: _romOk,
                    title: 'ROM',
                    children: [
                      Text(
                        _romOk
                            ? 'The ROM is in ${m.dir}'
                            : 'A ROM package is a .zip made from the firmware of your own E72.',
                        style: TextStyle(fontSize: 13, color: Colors.white.withValues(alpha: 0.7)),
                      ),
                      TextField(
                        controller: _url,
                        enabled: !_busy,
                        keyboardType: TextInputType.url,
                        decoration: const InputDecoration(
                          labelText: 'Link to the ROM package (.zip)',
                          border: OutlineInputBorder(),
                        ),
                      ),
                      Wrap(spacing: 8, children: [
                        FilledButton.tonalIcon(
                          onPressed: _busy ? null : _download,
                          icon: const Icon(Icons.download),
                          label: Text(_romOk ? 'Download again' : 'Download'),
                        ),
                        TextButton.icon(
                          onPressed: _busy ? null : _pickZip,
                          icon: const Icon(Icons.file_open_outlined),
                          label: const Text('Choose a .zip file'),
                        ),
                      ]),
                      if (_busy) ...[
                        LinearProgressIndicator(value: _progress),
                        Text(_busyText ?? '', style: const TextStyle(fontSize: 13)),
                      ],
                    ],
                  ),
                  if (canRunFast) _Step(
                    n: 3,
                    done: true,
                    title: 'Speed',
                    children: [
                      SpeedChoice(fast: m.config.fast, onChanged: _busy ? null : (v) => _keep(() => m.config.fast = v)),
                      if (m.config.fast)
                        Text('The phone then starts from the beginning the first time (one to two minutes) and asks for the date and time.',
                            style: TextStyle(fontSize: 13, color: Colors.white.withValues(alpha: 0.7))),
                    ],
                  ),
                  if (skinPictureThere) _Step(
                    n: canRunFast ? 4 : 3,
                    done: true,
                    title: 'Look',
                    children: [
                      SkinChoice(
                        skinOn: m.config.skinOn,
                        onChanged: _busy ? null : (v) => _keep(() => m.config.skinOn = v),
                      ),
                      Text('It can be changed later in Settings.',
                          style: TextStyle(fontSize: 13, color: Colors.white.withValues(alpha: 0.7))),
                    ],
                  ),
                ],
              ),
            ),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                child: Text(_error!, style: TextStyle(fontSize: 13, color: scheme.error)),
              ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
              child: SizedBox(
                width: double.infinity,
                height: 52,
                child: FilledButton.icon(
                  onPressed: _sdOk && _romOk && !_busy ? _start : null,
                  icon: const Icon(Icons.power_settings_new),
                  label: const Text('Start'),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Step extends StatelessWidget {
  final int n;
  final bool done;
  final String title;
  final List<Widget> children;
  const _Step({required this.n, required this.done, required this.title, required this.children});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Card(
      margin: const EdgeInsets.only(top: 16),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(children: [
              CircleAvatar(
                radius: 14,
                backgroundColor: done ? scheme.primary : scheme.surfaceContainerHighest,
                child: done
                    ? Icon(Icons.check, size: 18, color: scheme.onPrimary)
                    : Text('$n', style: const TextStyle(fontSize: 14)),
              ),
              const SizedBox(width: 12),
              Text(title, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 16)),
            ]),
            const SizedBox(height: 12),
            for (final c in children) Padding(padding: const EdgeInsets.only(bottom: 10), child: c),
          ],
        ),
      ),
    );
  }
}
