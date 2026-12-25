import 'dart:ffi';
import 'dart:io';

/// Ends Breeze at once, after everything has been saved and closed. A normal
/// end on Linux unloads the graphics driver while Flutter may still be
/// drawing on its own thread, which now and then crashed on the way out.
Never leaveNow() {
  if (Platform.isLinux) {
    DynamicLibrary.process()
        .lookupFunction<Void Function(Int32), void Function(int)>('_exit')(0);
  }
  exit(0);
}
