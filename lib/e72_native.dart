// The E72 machine (core/, put in the app by hook/build.dart).
import 'dart:ffi';

import 'package:ffi/ffi.dart';

// ignore_for_file: non_constant_identifier_names

const int lcdW = 320, lcdH = 240;

@Native<Int32 Function(Int32, Pointer<Pointer<Utf8>>, Pointer<Utf8>)>()
external int e72_start(int argc, Pointer<Pointer<Utf8>> argv, Pointer<Utf8> log);

@Native<Int64 Function(Pointer<Uint8>)>()
external int e72_frame(Pointer<Uint8> out);

@Native<Int64 Function()>()
external int e72_frames();

@Native<Void Function(Int32, Int32)>()
external void e72_key(int scan, int down);

@Native<Void Function(Int32)>()
external void e72_realtime(int on);

@Native<Int64 Function()>()
external int e72_icount();

@Native<Void Function(Int32)>()
external void e72_sound(int on);

@Native<Void Function(Int32, Pointer<Utf8>)>()
external void e72_card(int what, Pointer<Utf8> folder);

@Native<Int32 Function()>()
external int e72_card_busy();

@Native<Int64 Function(Pointer<Utf8>, Pointer<Utf8>)>()
external int e72_card_changed(Pointer<Utf8> image, Pointer<Utf8> folder);

@Native<Int32 Function(Pointer<Utf8>)>()
external int e72_save(Pointer<Utf8> path);

@Native<Int32 Function()>()
external int e72_saved();

@Native<Void Function()>()
external void e72_quit();

@Native<Int32 Function()>()
external int e72_running();

/// Starts the machine: 1 started, 0 already running, -1 no thread.
int startMachine(List<String> args, String log) {
  final argv = calloc<Pointer<Utf8>>(args.length);
  for (var i = 0; i < args.length; i++) {
    argv[i] = args[i].toNativeUtf8();
  }
  final l = log.toNativeUtf8();
  // The strings are copied by e72_start (strdup), so they can go.
  final r = e72_start(args.length, argv, l);
  for (var i = 0; i < args.length; i++) {
    calloc.free(argv[i]);
  }
  calloc.free(argv);
  calloc.free(l);
  return r;
}
