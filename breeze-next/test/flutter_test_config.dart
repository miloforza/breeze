import 'dart:async';
import 'dart:ffi';
import 'package:sqlite3/open.dart';

// Linux runtime packages supply the ABI soname without the development link.
Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  open.overrideFor(
    OperatingSystem.linux,
    () => DynamicLibrary.open('libsqlite3.so.0'),
  );
  await testMain();
}
