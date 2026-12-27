// The running E72 (core/): its arguments (Documents/e72/args.txt, from the ROM package, plus the
// app's own settings), the saved machine (Documents/e72/state.e72: CPU, RAM, devices and flash) and the ways to start
// it: go on from the saved machine, start afresh with the saved flash (settings, drive C: kept), or a new phone.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:archive/archive_io.dart';
import 'package:ffi/ffi.dart';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import 'e72_native.dart';

enum StartMode { resume, keepFlash, fresh }

/// The app's own settings for the machine (Documents/e72/config.json).
class MachineConfig {
  String sdFolder; // the memory card's folder ('' = the app's own "Memory card" folder)
  bool sdOn;
  bool simOn;
  String simOperator; // MCC MNC, e.g. 45204
  String simName; // the name the SIM gives (SPN)
  String simIccid;
  String simImsi;
  String simNumber;
  bool soundOn;
  bool skinOn; // the phone drawn as its picture; off: a large screen over plain keys
  bool statsOn; // the line of fps, instructions and phone time over the phone
  bool setupDone; // the first-start page has been through: the app opens on the phone itself
  bool sdChosen; // the memory card's folder was chosen on that page (or the app's own taken)
  String romUrl; // where the ROM package (a zip) was downloaded from

  MachineConfig({
    this.sdFolder = '',
    this.sdOn = true,
    this.simOn = true,
    this.simOperator = '45204',
    this.simName = 'Viettel',
    this.simIccid = '8984048000000000001',
    this.simImsi = '452040000000001',
    this.simNumber = '+84960000001',
    this.soundOn = true,
    this.skinOn = true,
    this.statsOn = true,
    this.setupDone = false,
    this.sdChosen = false,
    this.romUrl = '',
  });

  /// The virtual SIM and the network. The defaults are what the ROM package's machine was booted with.
  List<String> get simArgs => [
        '--sim', '--sim-plmn', simOperator, '--sim-imsi', simImsi, '--sim-iccid', simIccid, '--sim-spn', simName, '--sim-number', simNumber,
        '--cell', '--cell-rat', '3.5g', // the network (signal, 3.5G, operator name)
      ];

  Map<String, dynamic> toJson() => {
        'sdFolder': sdFolder, 'sdOn': sdOn, 'simOn': simOn, 'simOperator': simOperator, 'simName': simName,
        'simIccid': simIccid, 'simImsi': simImsi, 'simNumber': simNumber, 'soundOn': soundOn, 'skinOn': skinOn,
        'statsOn': statsOn, 'setupDone': setupDone, 'sdChosen': sdChosen, 'romUrl': romUrl,
      };

  factory MachineConfig.fromJson(Map<String, dynamic> j) {
    final d = MachineConfig();
    return MachineConfig(
      sdFolder: j['sdFolder'] as String? ?? d.sdFolder,
      sdOn: j['sdOn'] as bool? ?? d.sdOn,
      simOn: j['simOn'] as bool? ?? d.simOn,
      simOperator: j['simOperator'] as String? ?? d.simOperator,
      simName: j['simName'] as String? ?? d.simName,
      simIccid: j['simIccid'] as String? ?? d.simIccid,
      simImsi: j['simImsi'] as String? ?? d.simImsi,
      simNumber: j['simNumber'] as String? ?? d.simNumber,
      soundOn: j['soundOn'] as bool? ?? d.soundOn,
      skinOn: j['skinOn'] as bool? ?? d.skinOn,
      statsOn: j['statsOn'] as bool? ?? d.statsOn,
      setupDone: j['setupDone'] as bool? ?? d.setupDone,
      sdChosen: j['sdChosen'] as bool? ?? d.sdChosen,
      romUrl: j['romUrl'] as String? ?? d.romUrl,
    );
  }
}

class Machine extends ChangeNotifier {
  late final String docs, dir, statePath, logPath;
  MachineConfig config = MachineConfig();
  String? problem;
  bool running = false;
  bool saving = false;
  DateTime? lastSave;
  Timer? _autosave, _cardWatch;
  int _cardSeen = 0, _cardDone = 0;
  bool _cardChecking = false;
  VoidCallback? onCardUpdated; // the folder's changes have been put on the card

  /// The folder the memory card is made from.
  String get sdFolder => config.sdFolder.isNotEmpty ? config.sdFolder : '$docs/Memory card';

  Future<void> init() async {
    // On Android the app's external files folder (/sdcard/Android/data/uk.retrojar.e72_app/files): adb can put the
    // firmware there and the memory card folder can be reached from a computer.
    docs = Platform.isAndroid
        ? (await getExternalStorageDirectory() ?? await getApplicationDocumentsDirectory()).path
        : (await getApplicationDocumentsDirectory()).path;
    dir = '$docs/e72';
    statePath = '$dir/state.e72';
    logPath = '$docs/e72hw.log';
    final c = File('$dir/config.json');
    if (c.existsSync()) {
      try {
        config = MachineConfig.fromJson(jsonDecode(c.readAsStringSync()) as Map<String, dynamic>);
      } catch (_) {}
    }
    // the card's folder had a Vietnamese name before: the files in it stay the card's
    final before = Directory('$docs/Th\u1ebb nh\u1edb'), now = Directory('$docs/Memory card');
    try {
      if (before.existsSync() && !now.existsSync()) before.renameSync(now.path);
      if (config.sdFolder == before.path) config.sdFolder = '';
    } catch (e) {
      debugPrint('e72: the card folder keeps its old name: $e');
      if (config.sdFolder.isEmpty) config.sdFolder = before.path;
    }
    Directory(sdFolder).createSync(recursive: true);
  }

  void saveConfig() {
    e72_sound(config.soundOn ? 1 : 0);
    Directory(dir).createSync(recursive: true);
    File('$dir/config.json').writeAsStringSync(const JsonEncoder.withIndent('  ').convert(config.toJson()));
    notifyListeners();
  }

  bool get hasState => File(statePath).existsSync();

  /// The ROM is in place: the arguments, the ROM image and the flash (what a ROM package puts
  /// in the folder).
  bool get romReady =>
      File('$dir/args.txt').existsSync() && File('$dir/fw/core.rom').existsSync() && File('$dir/nand.img').existsSync();

  /// Downloads the ROM package from [url] and unpacks it into the folder; [progress] gets the bytes so far and the
  /// whole (0 when the server does not say). Throws on a failure.
  Future<void> downloadRom(String url, void Function(int got, int total) progress) async {
    Directory(dir).createSync(recursive: true);
    final zip = File('$dir/rom.zip.part');
    final client = HttpClient();
    try {
      final rq = await client.getUrl(Uri.parse(url));
      final rs = await rq.close();
      if (rs.statusCode != 200) throw HttpException('HTTP ${rs.statusCode}');
      final total = rs.contentLength > 0 ? rs.contentLength : 0;
      final out = zip.openWrite();
      var got = 0, shown = 0;
      await for (final chunk in rs) {
        out.add(chunk);
        got += chunk.length;
        if (got - shown >= 1 << 20 || got == total) {
          shown = got;
          progress(got, total);
        }
      }
      await out.close();
      await importRom(zip.path);
    } finally {
      client.close();
      if (zip.existsSync()) zip.deleteSync();
    }
  }

  /// Unpacks a ROM package (zip) into the folder: its files keep their paths (args.txt, fw/core.rom, nand.img...).
  /// A state.e72 in it (a phone booted to its home screen) is taken only when there is no saved machine yet.
  Future<void> importRom(String zipPath) async {
    Directory(dir).createSync(recursive: true);
    final hadState = hasState;
    final tmp = Directory('$dir/rom.unpack');
    if (tmp.existsSync()) tmp.deleteSync(recursive: true);
    await extractFileToDisk(zipPath, tmp.path);
    // the package's files may sit in one folder of their own (a zip of the e72 folder): go into it
    var root = tmp;
    final top = tmp.listSync();
    if (!File('${tmp.path}/args.txt').existsSync() && top.length == 1 && top.first is Directory) root = top.first as Directory;
    if (!File('${root.path}/args.txt').existsSync()) {
      tmp.deleteSync(recursive: true);
      throw const FormatException('This file is not a ROM package (no args.txt)');
    }
    for (final e in root.listSync(recursive: true)) {
      if (e is! File) continue;
      final rel = e.path.substring(root.path.length + 1);
      if (rel == 'state.e72' && hadState) continue;
      final to = File('$dir/$rel');
      to.parent.createSync(recursive: true);
      if (to.existsSync()) to.deleteSync();
      e.renameSync(to.path);
    }
    tmp.deleteSync(recursive: true);
    problem = null;
    notifyListeners();
  }

  List<String>? _args() {
    final f = File('$dir/args.txt');
    if (!f.existsSync()) {
      problem = 'There is no E72 ROM in\n$dir\n\nOpen the app again to choose a ROM package.';
      return null;
    }
    return f.readAsLinesSync().where((l) => l.isNotEmpty).map((l) => l.replaceAll(r'$DIR', dir)).toList();
  }

  /// Starts the machine; with [mode] resume it goes on from the saved machine when there is one.
  void start([StartMode mode = StartMode.resume]) {
    final args = _args();
    if (args == null) {
      notifyListeners();
      return;
    }
    if (mode == StartMode.fresh && hasState) File(statePath).renameSync('$statePath.old');
    if (config.sdOn) {
      Directory(sdFolder).createSync(recursive: true);
      args.addAll(['--sd', '$dir/sd.img', '--sd-dir', sdFolder]);
    }
    if (config.simOn) args.addAll(config.simArgs);
    if (hasState) args.addAll(mode == StartMode.keepFlash ? ['--flash-state', statePath] : ['--state', statePath]);
    final r = startMachine(args, logPath);
    e72_sound(config.soundOn ? 1 : 0);
    problem = r < 0 ? 'The phone could not be started.' : null;
    running = r >= 0;
    _autosave?.cancel();
    _autosave = Timer.periodic(const Duration(minutes: 3), (_) => save());
    _cardWatch?.cancel();
    _cardWatch = Timer.periodic(const Duration(seconds: 4), (_) => _watchCard());
    notifyListeners();
  }

  /// Saves the machine (CPU, RAM, devices, flash) to state.e72; true when done.
  Future<bool> save() async {
    if (!running || saving || e72_icount() < 0) {
      debugPrint('e72: no save (running $running, saving $saving)');
      return false;
    }
    saving = true;
    notifyListeners();
    final p = statePath.toNativeUtf8();
    final asked = e72_save(p) == 0;
    calloc.free(p);
    var r = 0;
    for (var k = 0; asked && k < 300 && r == 0; k++) {
      await Future.delayed(const Duration(milliseconds: 50));
      r = e72_saved();
    }
    saving = false;
    if (r == 1) lastSave = DateTime.now();
    notifyListeners();
    return r == 1;
  }

  /// The memory card taken out and put in again: the folder's files as they are now (what the phone wrote is copied
  /// to the folder first). With the card off in the settings it is only taken out.
  Future<void> reinsertCard() async {
    if (!running) return;
    _card(2);
    await Future.delayed(const Duration(seconds: 2));
    if (config.sdOn) _card(1);
  }

  void _card(int what) {
    final d = sdFolder.toNativeUtf8();
    e72_card(what, d);
    calloc.free(d);
  }

  static int _changed(String image, String folder) {
    final i = image.toNativeUtf8(), f = folder.toNativeUtf8();
    final r = e72_card_changed(i, f);
    calloc.free(i);
    calloc.free(f);
    return r;
  }

  /// Puts files added, changed or deleted in the card's folder on the card: the card is taken out and put in again. Only
  /// when the folder has stayed the same between two looks (nothing is being copied into it), and not again for changes
  /// that did not get on the card (it is full).
  Future<void> _watchCard() async {
    if (!running || !config.sdOn || saving || _cardChecking || e72_card_busy() != 0) return;
    _cardChecking = true;
    try {
      final image = '$dir/sd.img', folder = sdFolder;
      final now = await Isolate.run(() => _changed(image, folder));
      final still = now == _cardSeen;
      _cardSeen = now;
      if (now == 0 || now == _cardDone || !still || !running || e72_card_busy() != 0) return;
      _card(3);
      while (running && e72_card_busy() != 0) {
        await Future.delayed(const Duration(milliseconds: 500));
      }
      _cardDone = await Isolate.run(() => _changed(image, folder));
      if (_cardDone != now) onCardUpdated?.call();
    } finally {
      _cardChecking = false;
    }
  }

  /// Stops the machine and waits until it has gone.
  Future<void> stop() async {
    _autosave?.cancel();
    _cardWatch?.cancel();
    if (e72_running() == 0) return;
    e72_quit();
    for (var k = 0; k < 200 && e72_running() != 0; k++) {
      await Future.delayed(const Duration(milliseconds: 50));
    }
    running = false;
  }

  /// Stops the machine and starts it again: [StartMode.keepFlash] a restart with what the phone wrote kept,
  /// [StartMode.fresh] a new phone (the old state is kept as state.e72.old).
  Future<void> restart(StartMode mode) async {
    if (mode == StartMode.keepFlash) await save();
    await stop();
    start(mode);
  }
}
