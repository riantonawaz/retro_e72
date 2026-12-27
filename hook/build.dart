// Puts the machine's library (core/, built already) in the app: the code asset that lib/e72_native.dart binds to.
import 'dart:io';

import 'package:code_assets/code_assets.dart';
import 'package:hooks/hooks.dart';

void main(List<String> args) async {
  await build(args, (input, output) async {
    if (!input.config.buildCodeAssets) return;
    final c = input.config.code;
    if (c.targetOS != OS.android && c.targetOS != OS.iOS) return; // (flutter test on a computer: no machine there)
    final simulator = c.targetOS == OS.iOS && c.iOS.targetSdk == IOSSdk.iPhoneSimulator;
    final name = '${c.targetOS}${simulator ? '-simulator' : ''}-${c.targetArchitecture}';
    final lib = input.packageRoot.resolve('core/$name/${c.targetOS.dylibFileName('e72hw')}');
    if (!File.fromUri(lib).existsSync()) {
      throw UnsupportedError('No library for $name in core/ (${Directory.fromUri(input.packageRoot.resolve('core/')).listSync().whereType<Directory>().map((d) => d.uri.pathSegments.reversed.skip(1).first).join(', ')})');
    }
    output.dependencies.add(lib);
    output.assets.code.add(CodeAsset(package: input.packageName, name: 'e72_native.dart', linkMode: DynamicLoadingBundled(), file: lib));
  });
}
