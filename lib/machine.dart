// The running E72 (core/): its arguments (Documents/e72/args.txt, from the ROM package, plus the
// app's own settings), the saved machine (Documents/e72/state.e72: CPU, RAM, devices and flash) and the ways to start
// it: go on from the saved machine, start afresh with the saved flash (settings, drive C: kept), or a new phone.
import 'dart:async';
import 'dart:ffi' show Abi;
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:archive/archive_io.dart';
import 'package:ffi/ffi.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

import 'e72_native.dart';

enum StartMode { resume, keepFlash, fresh }

/// The app's own settings for the machine (Documents/e72/config.json).
class MachineConfig {
  String sdFolder; // the memory card's folder ('' = the app's own "Memory card" folder; on Android a picked one is a content:// uri)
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
  bool fast; // a processor of up to twice the E72's speed, where the device has it to spare
  bool fastNow; // the saved phone (state.e72) runs at that speed: it keeps the one it was started with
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
    this.fast = false,
    this.fastNow = false,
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
        'statsOn': statsOn, 'fast': fast, 'fastNow': fastNow, 'setupDone': setupDone, 'sdChosen': sdChosen, 'romUrl': romUrl,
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
      fast: j['fast'] as bool? ?? d.fast,
      fastNow: j['fastNow'] as bool? ?? d.fastNow,
      setupDone: j['setupDone'] as bool? ?? d.setupDone,
      sdChosen: j['sdChosen'] as bool? ?? d.sdChosen,
      romUrl: j['romUrl'] as String? ?? d.romUrl,
    );
  }
}

/// The phone's instructions a second (--cpu: for each cycle of its 38.4 MHz clock).
double phoneRate(bool fast) => (fast ? 20 : 10) * 38.4e6;

/// Arguments with the processor's speed (--cpu) for [fast].
List<String> withSpeed(List<String> args, bool fast) {
  final k = args.indexOf('--cpu');
  return k < 0 || k + 1 >= args.length ? [...args, '--cpu', fast ? '20' : '10'] : [...args.take(k + 1), fast ? '20' : '10', ...args.skip(k + 2)];
}

/// Where the card's folder is, for people: a picked one as "Internal storage/Games" instead of its uri.
String folderLabel(String folder) {
  if (!folder.startsWith('content://')) return folder;
  final parts = Uri.parse(folder).pathSegments, k = parts.indexOf('tree');
  final id = k >= 0 && k + 1 < parts.length ? parts[k + 1] : folder, c = id.indexOf(':');
  if (c < 0) return id;
  final volume = id.substring(0, c), rest = id.substring(c + 1);
  final where = volume == 'primary' ? 'Internal storage' : volume == 'home' ? 'Documents' : 'SD card $volume';
  return rest.isEmpty ? where : '$where/$rest';
}

/// Only where the phone's code is translated (64 bit Android) can there be speed to spare.
bool get canRunFast => Abi.current() == Abi.androidArm64;

class Machine extends ChangeNotifier {
  late final String docs, dir, statePath, logPath;
  MachineConfig config = MachineConfig();
  String? problem;
  bool running = false;
  bool saving = false;
  bool fastRunning = false; // the speed the phone runs at now
  DateTime? lastSave;
  Timer? _autosave, _cardWatch;
  int _cardSeen = 0, _cardDone = 0;
  DateTime _cardNext = DateTime(0);
  static const _folders = MethodChannel('e72/folder');
  String? cardProblem; // why the card's folder cannot be used, or null
  bool _cardChecking = false;
  VoidCallback? onCardUpdated; // the folder's changes have been put on the card

  /// The folder the memory card is made from.
  String get sdFolder => config.sdFolder.isNotEmpty ? config.sdFolder : '$docs/Memory card';

  bool get _picked => config.sdFolder.startsWith('content://');

  /// Lets the user pick a folder; its uri, with Android's right to read and write what is in it, or null. Throws a
  /// [PlatformException] with what is wrong. (The path alone would show the app the folder's folders but none of its files.)
  static Future<String?> pickFolder() => _folders.invokeMethod<String>('pick');

  /// Looks whether the card's folder can be used: [cardProblem].
  Future<void> checkFolder() async {
    String? p;
    if (Platform.isAndroid) {
      if (_picked) {
        p = await _folders.invokeMethod<String>('problem', config.sdFolder);
      } else if (!sdFolder.startsWith(docs)) {
        p = 'It was chosen in an earlier version of the app, which had no right to its files.'; // (up to 0.1.0: a path)
      }
      if (p == null) await _folders.invokeMethod<void>('only', _picked ? config.sdFolder : null);
    }
    if (p == cardProblem) return;
    cardProblem = p;
    notifyListeners();
  }

  /// What is in the card's folder but not on the card: no room for it, a name the card cannot have, not readable.
  List<String> cardLeftOut() {
    try {
      return [for (final l in File('$dir/sd.img.list').readAsLinesSync()) if (l.startsWith('x ')) l.split(' ').skip(4).join(' ')];
    } catch (_) {
      return const [];
    }
  }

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
    makeFolder();
  }

  /// The app's own folder for the card is made when it is not there; one the user picked is.
  void makeFolder() {
    if (!_picked && sdFolder.startsWith(docs)) Directory(sdFolder).createSync(recursive: true);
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
    if (!hadState && config.fastNow) {
      config.fastNow = false; // the package's phone was saved at the E72's speed
      saveConfig();
    }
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
    var args = _args();
    if (args == null) {
      notifyListeners();
      return;
    }
    // A saved phone keeps the speed it was started with: another one needs a restart.
    final fast = config.fast && canRunFast;
    if (mode == StartMode.resume && fast != config.fastNow) mode = StartMode.keepFlash;
    fastRunning = fast; // (fastNow follows when this phone has been saved: until then state.e72 is of the other speed)
    args = withSpeed(args, fast);
    if (mode == StartMode.fresh && hasState) File(statePath).renameSync('$statePath.old');
    if (config.sdOn) {
      makeFolder();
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
    if (r == 1) {
      lastSave = DateTime.now();
      if (config.fastNow != fastRunning) {
        config.fastNow = fastRunning;
        saveConfig();
      }
    }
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
    if (!running || !config.sdOn || saving || _cardChecking || e72_card_busy() != 0 || DateTime.now().isBefore(_cardNext)) return;
    _cardChecking = true;
    final began = DateTime.now();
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
      // (a picked folder with much in it takes a while to look through: a tenth of the time at most)
      final now = DateTime.now();
      _cardNext = now.add(now.difference(began) * 10);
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
