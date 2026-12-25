import 'dart:ffi';
import 'package:ffi/ffi.dart';
import '../src/headset.dart';

/// `PKEY_AudioEndpoint_FormFactor` values.
const _speakers = 1, _headphones = 3, _headset = 5;

final class _Guid extends Struct {
  @Uint32()
  external int a;
  @Uint16()
  external int b;
  @Uint16()
  external int c;
  @Array(8)
  external Array<Uint8> d;
}

final class _PropertyKey extends Struct {
  external _Guid id;
  @Uint32()
  external int pid;
}

/// PROPVARIANT: the type, then a value that is a number or a pointer.
final class _Variant extends Struct {
  @Uint16()
  external int type;
  @Uint16()
  external int r1;
  @Uint16()
  external int r2;
  @Uint16()
  external int r3;
  @Uint64()
  external int value;
  @Uint64()
  external int more;
}

typedef _Object = Pointer<Pointer<Pointer<Void>>>;

void _guid(_Guid g, int a, int b, int c, List<int> d) {
  g
    ..a = a
    ..b = b
    ..c = c;
  for (var i = 0; i < 8; i++) {
    g.d[i] = d[i];
  }
}

Pointer<Void> _method(_Object o, int slot) => (o.value + slot).value;

void _release(_Object o) {
  if (o == nullptr) return;
  _method(o, 2)
      .cast<NativeFunction<Uint32 Function(_Object)>>()
      .asFunction<int Function(_Object)>()(o);
}

/// The default playback device, or the one with [id], from Windows Core Audio.
/// Null when there is none. [named] gets its full name.
AudioOutput? windowsOutput([
  String? id,
  void Function(String name)? named,
]) => using((arena) {
  final ole = DynamicLibrary.open('ole32.dll');
  // Harmless when Flutter has already set COM up on this thread.
  ole.lookupFunction<
    Int32 Function(Pointer<Void>, Uint32),
    int Function(Pointer<Void>, int)
  >('CoInitializeEx')(nullptr, 2);
  final create = ole
      .lookupFunction<
        Int32 Function(
          Pointer<_Guid>,
          Pointer<Void>,
          Uint32,
          Pointer<_Guid>,
          Pointer<_Object>,
        ),
        int Function(
          Pointer<_Guid>,
          Pointer<Void>,
          int,
          Pointer<_Guid>,
          Pointer<_Object>,
        )
      >('CoCreateInstance');
  final clear = ole
      .lookupFunction<
        Int32 Function(Pointer<_Variant>),
        int Function(Pointer<_Variant>)
      >('PropVariantClear');

  // MMDeviceEnumerator and IMMDeviceEnumerator.
  final cls = arena<_Guid>(), iid = arena<_Guid>();
  _guid(cls.ref, 0xBCDE0395, 0xE52F, 0x467C, const [
    0x8E, 0x3D, 0xC4, 0x57, 0x92, 0x91, 0x69, 0x2E, //
  ]);
  _guid(iid.ref, 0xA95664D2, 0x9614, 0x4F35, const [
    0xA7, 0x46, 0xDE, 0x8D, 0xB6, 0x36, 0x17, 0xE6, //
  ]);
  final out = arena<_Object>()..value = nullptr;
  if (create(cls, nullptr, 0x17, iid, out) < 0) return null;
  final devices = out.value;
  _Object device = nullptr, store = nullptr;
  try {
    out.value = nullptr;
    final found = id == null
        ? _method(devices, 4) // GetDefaultAudioEndpoint(eRender, eMultimedia)
              .cast<
                NativeFunction<
                  Int32 Function(_Object, Int32, Int32, Pointer<_Object>)
                >
              >()
              .asFunction<int Function(_Object, int, int, Pointer<_Object>)>()(
            devices,
            0,
            1,
            out,
          )
        : _method(devices, 5) // GetDevice
              .cast<
                NativeFunction<
                  Int32 Function(_Object, Pointer<Utf16>, Pointer<_Object>)
                >
              >()
              .asFunction<
                int Function(_Object, Pointer<Utf16>, Pointer<_Object>)
              >()(devices, id.toNativeUtf16(allocator: arena), out);
    if (found < 0 || out.value == nullptr) return null;
    device = out.value;
    out.value = nullptr;
    final opened = _method(device, 4) // OpenPropertyStore(STGM_READ)
        .cast<
          NativeFunction<Int32 Function(_Object, Uint32, Pointer<_Object>)>
        >()
        .asFunction<int Function(_Object, int, Pointer<_Object>)>()(
      device,
      0,
      out,
    );
    if (opened < 0 || out.value == nullptr) return null;
    store = out.value;
    final read = _method(store, 5) // IPropertyStore::GetValue
        .cast<
          NativeFunction<
            Int32 Function(_Object, Pointer<_PropertyKey>, Pointer<_Variant>)
          >
        >()
        .asFunction<
          int Function(_Object, Pointer<_PropertyKey>, Pointer<_Variant>)
        >();

    T? value<T>(
      void Function(Pointer<_PropertyKey>) key,
      T? Function(_Variant) take,
    ) {
      final k = arena<_PropertyKey>(), v = arena<_Variant>();
      key(k);
      if (read(store, k, v) < 0) return null;
      final result = take(v.ref);
      clear(v);
      return result;
    }

    final form = value<int>((k) {
      _guid(k.ref.id, 0x1DA5D803, 0xD492, 0x4EDD, const [
        0x8C, 0x23, 0xE0, 0xC0, 0xFF, 0xEE, 0x7F, 0x0E, //
      ]);
      k.ref.pid = 0;
    }, (v) => v.type == 19 ? v.value & 0xFFFFFFFF : null); // VT_UI4
    final name =
        value<String>((k) {
          _guid(k.ref.id, 0xA45C254E, 0xDF1C, 0x4EFD, const [
            0x80, 0x20, 0x67, 0xD1, 0x46, 0xA8, 0x50, 0xE0, //
          ]);
          k.ref.pid = 14; // PKEY_Device_FriendlyName
        }, (v) => v.type == 31 && v.value != 0
            ? Pointer<Utf16>.fromAddress(v.value).toDartString()
            : null) ??
        '';
    named?.call(name);
    return describeWindowsOutput(name, form);
  } finally {
    _release(store);
    _release(device);
    _release(devices);
  }
});

/// Sound chips on the motherboard, whose jacks cannot name what is plugged in.
final _onboard = RegExp(
  r'realtek|high definition audio|conexant|synaptics|cirrus|idt |sound ?max|intel|amd ',
  caseSensitive: false,
);

/// [name] looks like `Headphones (WH-1000XM4 Stereo)`.
AudioOutput? describeWindowsOutput(String name, int? form) {
  if (name.isEmpty) return null;
  final inner = RegExp(r'\((.*)\)\s*$').firstMatch(name)?[1]?.trim();
  // Some drivers share one "Speaker/Headphone" output and never say which is in
  // use. That one keeps its own remembered choice, like an unknown headset.
  final shared = RegExp('speaker.*headphone', caseSensitive: false);
  if (matchHeadset(name).isEmpty && !shared.hasMatch(name)) {
    if (form == _speakers && _onboard.hasMatch(inner ?? name)) {
      return const AudioOutput.speakers();
    }
    if ((form == _headphones || form == _headset) &&
        _onboard.hasMatch(inner ?? name)) {
      return const AudioOutput.headphoneJack();
    }
  }
  final device = (inner == null || inner.isEmpty ? name : inner)
      .replaceFirst(RegExp(r'^\d+- '), '')
      .replaceFirst(RegExp(r' (Stereo|Hands-Free( AG Audio)?)$'), '');
  return AudioOutput(device);
}
