import 'dart:convert';
import 'package:breeze_next/breeze_next.dart';
import 'package:breeze_next/desktop/output_watch.dart';
import 'package:breeze_next/desktop/windows_output.dart';
import 'package:breeze_next/ui/components/headset_card.dart';
import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter/material.dart' hide Page;
import 'package:flutter_test/flutter_test.dart';
import 'package:riverpod/riverpod.dart';
import 'support.dart';

const _sony = 'sony-wh-1000xm4', _airpods = 'apple-airpods-4';
const _speakers = AudioOutput.speakers(), _jack = AudioOutput.headphoneJack();
const _xm4 = AudioOutput('WH-1000XM4');

BreezeUiController _make() {
  final container = ProviderContainer(
    overrides: [
      engineProvider.overrideWithValue(Engine()),
      dbProvider.overrideWithValue(BreezeDb(NativeDatabase.memory())),
      clientVersionProvider.overrideWithValue('1'),
      resolverProvider.overrideWithValue(
        StreamResolver((id, token) async => throw StateError('offline')),
      ),
    ],
  );
  return BreezeUiController(container);
}

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  group('Recognising headsets', () {
    const names = {
      'WH-1000XM4': ['sony-wh-1000xm4'],
      'LE_WH-1000XM4': ['sony-wh-1000xm4'],
      'Headphones (WH-1000XM4 Stereo)': ['sony-wh-1000xm4'],
      'WF-1000XM4': ['sony-wf-1000xm4'],
      'AirPods Pro 2': ['apple-airpods-pro-2'],
      'AirPods 5': ['apple-airpods-5'],
      'AirPods Max': ['apple-airpods-max'],
      'AirPods Pro': ['apple-airpods-pro', 'apple-airpods-pro-2'],
      'JBL TUNE510BT': ['jbl-tune-510bt'],
      'Bose QuietComfort 45': ['bose-qc45'],
      'PRO X 2 LIGHTSPEED': ['logitech-g-pro-x-2-lightspeed'],
      // Models without a profile never borrow their sibling's.
      'WH-1000XM6': <String>[],
      'AirPods 6': <String>[],
      'AirPods Pro 3': <String>[],
      'Galaxy Buds2': <String>[],
      'JBL Flip 6': <String>[],
      'Meteor Lake-P HD Audio Controller Speaker': <String>[],
    };
    names.forEach((name, ids) {
      test(name, () => expect(matchHeadset(name), ids));
    });

    test('renamed AirPods list the plain models only', () {
      final found = matchHeadset('Sam’s AirPods');
      expect(found, containsAll([_airpods, 'apple-airpods-5', 'apple-airpods-3']));
      expect(found.any((id) => RegExp('pro|max').hasMatch(id)), isFalse);
    });

    test('every profile knows its own name', () {
      for (final e in autoEq.entries) {
        expect(
          matchHeadset('${e.value.brand} ${e.value.model}'),
          contains(e.key),
        );
      }
    });
  });

  group('Switching profiles', () {
    late BreezeUiController ui;
    late List<List<int>> sent;
    setUp(() {
      ui = _make();
      sent = [];
      ui.onEqChanged = (bands, enabled, {bassBoost = 0, spatial = SpatialMode.off}) async {
        sent.add(bands);
      };
    });
    tearDown(() => ui.dispose());

    Future<void> plug(WidgetTester tester, AudioOutput output) async {
      ui.outputChanged(output);
      await tester.pump(const Duration(seconds: 1));
    }

    testWidgets('off on speakers, back with the headset, all else kept', (tester) async {
      ui
        ..selectEqPreset('rock')
        ..setBassBoost(7)
        ..setSpatialMode(SpatialMode.values.last);
      await plug(tester, _speakers);
      expect(ui.autoEqProfileId, isNull);
      await plug(tester, _xm4);
      expect(ui.headsetCandidates, [_sony]);
      expect(ui.autoEqProfileId, isNull, reason: 'asks before changing');
      ui.answerHeadset(HeadsetChoice.always, _sony);
      expect((ui.headsetCandidates.length, ui.autoEqProfileId), (0, _sony));
      expect(sent.last, combineBands(presets['rock']!, autoEq[_sony]!.bands));
      await plug(tester, _speakers);
      expect(ui.autoEqProfileId, isNull);
      expect(sent.last, presets['rock']);
      await plug(tester, _xm4);
      expect((ui.headsetCandidates.length, ui.autoEqProfileId), (0, _sony));
      expect((ui.eqPreset, ui.bassBoost, ui.spatialMode), ('rock', 7, SpatialMode.values.last));
    });

    testWidgets('just this time asks again; never does not', (tester) async {
      await plug(tester, _xm4);
      ui.answerHeadset(HeadsetChoice.once, _sony);
      expect(ui.autoEqProfileId, _sony);
      await plug(tester, _speakers);
      await plug(tester, _xm4);
      expect(ui.headsetCandidates, isNotEmpty);
      ui.answerHeadset(HeadsetChoice.never, _sony);
      await plug(tester, _speakers);
      await plug(tester, _xm4);
      expect((ui.headsetCandidates.length, ui.autoEqProfileId), (0, null));
    });

    testWidgets('AirPods to Sony and back, silently, after a restart too', (tester) async {
      const pods = AudioOutput('AirPods 4');
      await plug(tester, _xm4);
      ui.answerHeadset(HeadsetChoice.always, _sony);
      await plug(tester, pods);
      ui.answerHeadset(HeadsetChoice.always, _airpods);
      final next = _make()..applySettings(ui.settingsJson);
      addTearDown(next.dispose);
      for (final (output, id) in [(_xm4, _sony), (pods, _airpods), (_speakers, null), (_xm4, _sony)]) {
        next.outputChanged(output);
        await tester.pump(const Duration(seconds: 1));
        expect((next.headsetCandidates.length, next.autoEqProfileId), (0, id));
      }
    });

    testWidgets('a choice made by hand is kept for that headset', (tester) async {
      await plug(tester, _xm4);
      ui.dismissHeadset();
      expect(ui.headsetCandidates, isEmpty);
      ui.selectAutoEq('bose-qc45');
      await plug(tester, _speakers);
      await plug(tester, _xm4);
      expect((ui.headsetCandidates.length, ui.autoEqProfileId), (0, 'bose-qc45'));
      ui.selectAutoEq(null);
      await plug(tester, _speakers);
      await plug(tester, _xm4);
      expect((ui.headsetCandidates.length, ui.autoEqProfileId), (0, null));
    });

    testWidgets('the jack offers the last profile; strangers are left alone', (tester) async {
      ui.selectAutoEq(_sony);
      await plug(tester, _speakers);
      for (final name in ['JBL Flip 6', 'LG TV', 'AirPods 6']) {
        await plug(tester, AudioOutput(name));
        expect((ui.headsetCandidates.length, ui.autoEqProfileId), (0, null), reason: name);
      }
      await plug(tester, _jack);
      expect(ui.headsetCandidates, [_sony]);
    });

    testWidgets('hopping through the speakers while connecting changes nothing', (tester) async {
      await plug(tester, _xm4);
      ui.answerHeadset(HeadsetChoice.always, _sony);
      sent.clear();
      ui.outputChanged(_speakers);
      await tester.pump(const Duration(milliseconds: 300));
      ui.outputChanged(_xm4);
      await tester.pump(const Duration(seconds: 1));
      expect(sent, isEmpty);
    });

    testWidgets('unplugging withdraws the question', (tester) async {
      await plug(tester, _xm4);
      expect(ui.headsetCandidates, [_sony]);
      await plug(tester, _speakers);
      expect(ui.headsetCandidates, isEmpty);
    });

    testWidgets('turned off, everything stays manual', (tester) async {
      ui
        ..setAutoHeadset(false)
        ..selectAutoEq(_sony);
      await plug(tester, _speakers);
      await plug(tester, const AudioOutput('AirPods 4'));
      expect((ui.headsetCandidates.length, ui.autoEqProfileId), (0, _sony));
    });

    testWidgets('an update keeps the old profile and asks once', (tester) async {
      ui.applySettings({'autoEq': _sony});
      await plug(tester, _xm4);
      expect(ui.autoEqProfileId, _sony);
      expect(ui.headsetCandidates, [_sony]);
    });
  });

  group('Each device keeps its own sound', () {
    const pods = AudioOutput('AirPods 5');
    late BreezeUiController ui;
    late List<(List<int>, int, SpatialMode)> sent;
    void listen(BreezeUiController ui) {
      ui.onEqChanged = (bands, enabled, {bassBoost = 0, spatial = SpatialMode.off}) async {
        sent.add((bands, bassBoost, spatial));
      };
    }

    setUp(() {
      sent = [];
      listen(ui = _make());
    });
    tearDown(() => ui.dispose());

    Future<void> plug(WidgetTester tester, AudioOutput output, [BreezeUiController? to]) async {
      (to ?? ui).outputChanged(output);
      await tester.pump(const Duration(seconds: 1));
    }

    (String, bool, int, SpatialMode) sound(BreezeUiController ui) =>
        (ui.eqPreset, ui.eqEnabled, ui.bassBoost, ui.spatialMode);
    const plain = ('flat', true, 0, SpatialMode.off);
    const rich = ('rock', true, 6, SpatialMode.surround);

    void enrich(BreezeUiController ui) => ui
      ..selectEqPreset('rock')
      ..setBassBoost(6)
      ..setSpatialMode(SpatialMode.surround);

    testWidgets('speakers plain, AirPods 5 rich, there and back', (tester) async {
      await plug(tester, _speakers);
      await plug(tester, pods);
      expect(sound(ui), plain, reason: 'a new headset starts with what plays');
      ui.answerHeadset(HeadsetChoice.always, 'apple-airpods-5');
      enrich(ui);
      sent.clear();
      await plug(tester, _speakers);
      expect((sound(ui), ui.autoEqProfileId), (plain, null));
      expect(sent, hasLength(1), reason: 'profile and sound change in one step');
      expect(sent.single.$1, everyElement(0));
      await plug(tester, pods);
      expect((sound(ui), ui.autoEqProfileId), (rich, 'apple-airpods-5'));
      expect(sent, hasLength(2));
      expect(sent.last.$1, combineBands(presets['rock']!, autoEq['apple-airpods-5']!.bands));
      expect((sent.last.$2, sent.last.$3), (6, SpatialMode.surround));
    });

    testWidgets('custom sliders and a switched-off EQ come back too', (tester) async {
      await plug(tester, _speakers);
      ui
        ..setEqBand(0, 5)
        ..setEqEnabled(false);
      await plug(tester, _jack);
      ui
        ..setEqEnabled(true)
        ..setEqBand(0, -3);
      await plug(tester, _speakers);
      expect((ui.eqPreset, ui.eqEnabled, ui.eqBands.first), ('custom', false, 5));
      await plug(tester, _jack);
      expect((ui.eqPreset, ui.eqEnabled, ui.eqBands.first), ('custom', true, -3));
    });

    testWidgets('kept after a restart on the other device', (tester) async {
      await plug(tester, _speakers);
      await plug(tester, pods);
      enrich(ui);
      final saved = jsonDecode(jsonEncode(ui.settingsJson)) as Map<String, Object?>;
      final next = _make()..applySettings(saved);
      addTearDown(next.dispose);
      listen(next);
      await plug(tester, _speakers, next);
      expect(sound(next), plain);
      await plug(tester, pods, next);
      expect(sound(next), rich);
    });

    testWidgets('off: one sound everywhere; on again: starts from it', (tester) async {
      await plug(tester, _speakers);
      await plug(tester, pods);
      ui.setDeviceSound(false);
      enrich(ui);
      await plug(tester, _speakers);
      expect(sound(ui), rich);
      ui.setDeviceSound(true);
      expect(sound(ui), rich, reason: 'the switch itself changes no sound');
      await plug(tester, pods);
      expect(sound(ui), plain, reason: 'what it had before');
      final next = _make()..applySettings({...ui.settingsJson, 'deviceSound': false});
      addTearDown(next.dispose);
      expect(next.deviceSound, isFalse);
    });

    testWidgets('works without automatic headset profiles', (tester) async {
      ui.setAutoHeadset(false);
      await plug(tester, _speakers);
      await plug(tester, pods);
      enrich(ui);
      await plug(tester, _speakers);
      expect((sound(ui), ui.headsetCandidates.length), (plain, 0));
    });

    testWidgets('a short hop while connecting mixes nothing up', (tester) async {
      await plug(tester, _speakers);
      await plug(tester, pods);
      enrich(ui);
      sent.clear();
      ui.outputChanged(_speakers);
      await tester.pump(const Duration(milliseconds: 300));
      await plug(tester, pods);
      expect((sound(ui), sent.length), (rich, 0));
    });

    test('broken saved data is ignored; settings from before keep their sound', () {
      ui.applySettings({
        'bassBoost': 4,
        'sounds': {'speaker': {'eqBands': [1]}, 'jack': 3, 'x': {'eqEnabled': true}},
      });
      expect((ui.deviceSound, ui.bassBoost), (true, 4));
      ui.outputChanged(_speakers);
      expect(ui.bassBoost, 4);
    });
  });

  group('The pop-up', () {
    for (final wide in [true, false]) {
      testWidgets(wide ? 'on PC' : 'on a phone', (tester) async {
        final ui = _make();
        await tester.binding.setSurfaceSize(wide ? const Size(1280, 800) : const Size(393, 852));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        await tester.pumpWidget(BreezeApp(controller: ui, loadNetworkImage: false));
        Future<void> settle() async {
          for (var i = 0; i < 12; i++) {
            await tester.pump(const Duration(milliseconds: 100));
          }
        }

        Finder key(String k) => find.byKey(ValueKey(k));
        ui.outputChanged(const AudioOutput('AirPods'));
        await settle();
        expect(find.text('AirPods'), findsOneWidget);
        await tester.tap(key('headset-always'));
        await settle();
        expect(ui.headsetCandidates, isNotEmpty, reason: 'no model picked yet');
        await tester.tap(key('headset-model'));
        await settle();
        await tester.tap(key('headset-model-$_airpods'));
        await settle();
        await tester.tap(key('headset-always'));
        await settle();
        expect((ui.headsetCandidates.length, ui.autoEqProfileId), (0, _airpods));

        // Never in the way: no backdrop, small, and gone after a while.
        ui.outputChanged(_speakers);
        await settle();
        ui.outputChanged(_xm4);
        await settle();
        expect(ui.activeSheet, isNull);
        final box = tester.getSize(key('headset-card'));
        expect(box.width, lessThanOrEqualTo(400));
        expect(box.height, lessThan(150));
        await tester.tapAt(tester.getCenter(find.byType(BreezeApp)) + const Offset(0, 300));
        await settle();
        expect(ui.headsetCandidates, isNotEmpty);
        await tester.pump(BreezeHeadsetCard.stays);
        for (var i = 0; i < 16; i++) {
          await tester.pump(const Duration(seconds: 1));
        }
        await settle();
        expect(key('headset-card'), findsNothing);
        expect(ui.autoEqProfileId, isNull);
        ui.outputChanged(const AudioOutput('AirPods'));
        await settle();
        expect(ui.autoEqProfileId, _airpods);

        ui.openSheet(BreezeSheetType.eq);
        await settle();
        await tester.ensureVisible(key('headset-auto'));
        expect(find.text('Playing on: AirPods'), findsOneWidget);
        await tester.tap(key('headset-auto'));
        await settle();
        expect(ui.autoHeadset, isFalse);
        await tester.ensureVisible(key('device-sound'));
        expect(ui.deviceSound, isTrue);
        await tester.tap(key('device-sound'));
        await settle();
        expect(ui.deviceSound, isFalse);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
      });
    }
  });

  group('What the system says', () {
    Json sink(Json props, {String? port, String description = 'x'}) => {
      'name': 's',
      'description': description,
      'active_port': 'p',
      'ports': [
        if (port != null) {'name': 'p', 'type': port},
      ],
      'properties': props,
    };

    test('Linux', () {
      AudioOutput? read(Json s) => pulseOutput([s], 's');
      const pci = {'device.bus': 'pci'};
      expect(read(sink(pci, port: 'Speaker')), _speakers);
      expect(read(sink(pci, port: 'Headphones')), _jack);
      expect(read(sink(pci, port: 'HDMI', description: 'LG TV'))?.name, 'LG TV');
      expect(
        read(sink({'device.bus': 'bluetooth'}, port: 'Headset', description: 'WH-1000XM4')),
        _xm4,
      );
      expect(
        read(sink({
          'device.bus': 'usb',
          'device.product.name': 'G522 Gaming Headset',
        }, description: 'My headset'))?.name,
        'G522 Gaming Headset',
      );
      expect(pulseOutput(const [], 's'), isNull);
      Json port(String name, String availability) => {
        'name': name,
        'active_port': 'p',
        'ports': [
          {'name': 'other', 'availability': 'not available'},
          {'name': 'p', 'availability': availability},
        ],
      };
      expect(
        unpluggedSinks([
          port('hdmi', 'not available'),
          port('speaker', 'availability unknown'),
          port('tv', 'available'),
          {'name': 'virtual', 'ports': <Object>[]},
        ]),
        {'hdmi'},
      );
    });

    test('Windows', () {
      expect(describeWindowsOutput('Speakers (Realtek(R) Audio)', 1), _speakers);
      expect(describeWindowsOutput('Headphones (Realtek(R) Audio)', 3), _jack);
      expect(describeWindowsOutput('Headphones (WH-1000XM4 Stereo)', 3), _xm4);
      expect(describeWindowsOutput('Speakers (2- G522 LIGHTSPEED)', 1)?.name, 'G522 LIGHTSPEED');
      final shared = describeWindowsOutput('Speaker/Headphone (Realtek(R) Audio)', 1);
      expect((shared?.speaker, shared?.jack), (false, false));
      expect(describeWindowsOutput('', null), isNull);
    });
  });
}
