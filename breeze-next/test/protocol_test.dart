import 'dart:convert';
import 'dart:io';
import 'package:breeze_next/breeze_next.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:drift/native.dart';
import 'support.dart';

void main() {
  test(
    'Incoming transfers keep queue identity and distinguish yield and command',
    () {
      final t = Transport(
        Timeline([entry(0), entry(1)], index: 1),
        position: 3.5,
      );
      final transfer =
          RelayEvent.decode(jsonEncode(t.transfer('living-room'))) as Transfer;
      expect(transfer.playback.position, 3.5);
      expect(transfer.playback.timeline.current!.queueId, 'q1');
      final cmd =
          RelayEvent.decode(jsonEncode(Transport.remote('phone', 'pause')))
              as RemoteCommand;
      expect(cmd.command, 'pause');
      final yieldTo =
          RelayEvent.decode(
                '{"type":"yield","toDeviceId":"tv","toDeviceName":"TV"}',
              )
              as YieldTo;
      expect(yieldTo.id, 'tv');
      expect(
        () => Transport.fromPlayback({
          ...object(t.transfer('tv')['playback']),
          'queueIndex': 0,
        }),
        throwsFormatException,
      );
    },
  );
  test('Signed-in requests say which app and version they come from', () async {
    final said = <String, Object?>{};
    final cloud = Cloud(
      stub((o) {
        said[o.path.split('/').last] = o.headers['X-Breeze-App'];
        return (
          200,
          {
            'user': {'id': 'u'},
            'accessToken': 'a',
            'refreshToken': 'r',
          },
        );
      }),
      Vault(),
      'https://cloud.example',
      deviceId: 'd',
      deviceName: 'Desk',
      platform: 'linux',
      version: desktopVersion,
    );
    await cloud.login('a', 'b');
    await cloud.devices();
    expect(said, {'login': null, 'devices': 'linux/$desktopVersion'});
    expect(
      File('pubspec.yaml').readAsStringSync(),
      contains('\nversion: $desktopVersion\n'),
    );
  });
  test(
    'Rejected refresh clears the session, transient failures retain it',
    () async {
      int status = 503;
      final cloud = Cloud(
        stub((o) {
          if (o.path.endsWith('/login'))
            return (
              200,
              {
                'user': {'id': 'device'},
                'accessToken': 'a',
                'refreshToken': 'r',
              },
            );
          return (
            o.path.endsWith('/refresh') ? status : 401,
            {'error': 'offline'},
          );
        }),
        Vault(),
        'https://cloud.example',
        deviceId: 'd',
        deviceName: 'Desk',
        platform: 'desktop',
      );
      var signedOut = 0;
      cloud.onSignedOut = () => signedOut++;
      await cloud.login('a', 'b');
      await expectLater(cloud.devices(), throwsA(isA<CloudError>()));
      expect(await cloud.user(), isNotNull);
      expect(signedOut, 0);
      status = 401;
      await expectLater(cloud.devices(), throwsA(isA<CloudError>()));
      expect(await cloud.user(), isNull);
      expect(signedOut, 1);
    },
  );
  test('a sign-out without a connection is told to the server later', () async {
    var status = 503, logins = 0;
    final told = <Object?>[];
    final vault = Vault();
    Cloud make() => Cloud(
      stub((o) {
        if (o.path.endsWith('/login')) {
          return (
            200,
            {
              'user': {'id': 'me'},
              'accessToken': 'a',
              'refreshToken': 'r${logins++}',
            },
          );
        }
        if (status == 200) told.add((o.data as Map)['refreshToken']);
        return (status, {'ok': true});
      }),
      vault,
      'https://cloud.example',
      deviceId: 'd',
      deviceName: 'Desk',
      platform: 'desktop',
    );
    final cloud = make();
    await cloud.login('a', 'b');
    await cloud.logout();
    expect(await cloud.user(), isNull);
    expect(told, isEmpty);
    // Signed in again before it got through: only the old sign-in ends.
    await cloud.login('a', 'b');
    status = 200;
    final restarted = make();
    await restarted.finishLogout();
    await restarted.finishLogout();
    expect(told, ['r0']);
    expect(await restarted.user(), isNotNull);
  });
  test(
    'Together v2 matches JS queue splice, anchor checks and projected position',
    () {
      final before = rows(legacy['before']), after = rows(legacy['after']);
      final edit = queueEdit(before, after)!;
      expect(edit, legacy['edit']);
      expect(queueEdit(before, before), isNull);
      expect(applyQueueEdit(before, edit), after);
      expect(applyQueueEdit(before, {...edit, 'beforeId': 'wrong'}), isNull);
      expect(
        applyQueueEdit(before, {
          ...edit,
          'remove': ['wrong'],
        }),
        isNull,
      );
      expect(
        projectedPosition(object(legacy['playback']), 2500),
        legacy['position'],
      );
      expect(
        projectedPosition({
          ...object(legacy['playback']),
          'loading': true,
        }, 2500),
        10,
      );
      final transport = Transport(
        Timeline([entry(0), entry(1)]),
        position: 12,
        playing: true,
      );
      final full = transport.sync();
      expect(full['playback']['positionSec'], 12);
      expect(full['playback']['queue'], hasLength(2));
      final delta = transport.sync(
        previous: transport.queue.take(1).toList(),
        reason: 'seek',
      );
      expect(delta['playback'].containsKey('queue'), false);
      expect(delta['queueEdit']['at'], 1);
      expect(decodeMessage(jsonEncode(delta)), delta);
    },
  );
  test('Room invite, welcome, delta gap, snapshot and membership transfer', () {
    final uri = roomUri(
      'https://cloud.example',
      'breeze://together/ABC-234',
      memberId: 'id',
      name: 'A & B',
      platform: 'desktop',
      host: true,
    );
    expect(uri.path, '/v1/together/rooms/ABC234/ws');
    expect(uri.scheme, 'wss');
    expect(uri.queryParameters, {
      'protocol': '2',
      'memberId': 'id',
      'name': 'A & B',
      'platform': 'desktop',
      'host': '1',
    });
    expect(roomCode('https://cloud.example/together/abc234'), 'ABC234');
    expect(() => roomCode('ABCO01'), throwsFormatException);
    final room = Room('abc234', 'id');
    final welcome = {
      'code': 'ABC234',
      'participants': [
        {'id': 'id'},
      ],
      'hostId': 'id',
      'rev': 1,
      'playback': {'queue': legacy['before']},
    };
    room.receive({
      'type': 'welcome',
      'state': {...welcome, 'participants': []},
    }, 0);
    expect(room.state, isNull);
    room.receive({'type': 'welcome', 'state': welcome}, 0);
    expect(room.host, isTrue);
    expect(room.protocol, 1);
    final command = {'type': 'command', 'commandId': 'a', 'command': 'next'};
    expect(room.acceptCommand(command), isTrue);
    expect(room.acceptCommand(command), isFalse);
    room.receive({
      'type': 'delta',
      'base': 1,
      'rev': 2,
      'changes': {
        'hostId': 'guest',
        'queueEdit': legacy['edit'],
        'playback': {'playing': true},
      },
    }, 0);
    expect(room.host, isFalse);
    expect(room.state!['playback']['queue'], legacy['after']);
    expect(room.receive({'type': 'delta', 'base': 3, 'rev': 4}, 0), {
      'type': 'recover',
    });
    expect(room.recovering, isTrue);
    room.receive({
      'type': 'snapshot',
      'state': {...welcome, 'rev': 4},
    }, 0);
    room.receive({'type': 'state', 'state': welcome}, 0);
    expect(room.state!['rev'], 4);
    expect(room.recovering, isFalse);
    room.receive({
      'type': 'pong',
      'clientSentAt': 1000,
      'serverTimeMs': 1100,
    }, 1040);
    expect(room.offsetMs, 80);
    room.receive({'type': 'ended'}, 0);
    expect(room.state, isNull);
  });
  test(
    'Play On state, transfer and command JSON match JS including bounded queue',
    () {
      final t = Transport(
        Timeline(List.generate(140, (i) => entry(i)), index: 45),
        position: 11,
        loading: true,
        revision: 7,
      );
      final presence = decodeMessage(jsonEncode(t.presence(1000)));
      expect(presence['active'], true);
      final pb = object(presence['playback']);
      expect(pb['queueCount'], 140);
      expect(pb['queueIndex'], legacy['window']['queueIndex']);
      expect(
        rows(pb['queue']).map((e) => e['queueId']),
        rows(legacy['window']['queue']).map((e) => e['queueId']),
      );
      expect(pb['updatedAt'], 1000);
      final transfer = t.transfer('tv');
      expect(transfer['playback']['currentTime'], 11);
      expect(transfer['playback']['playing'], true);
      expect(transfer['playback']['duration'], 180);
      expect(transfer['playback']['volume'], isNull);
      expect(Transport.remote('tv', 'seek', {'seconds': 5}), {
        'type': 'command',
        'targetDeviceId': 'tv',
        'command': 'seek',
        'payload': {'seconds': 5},
      });
      final roster = DeviceRoster();
      for (final now in [1100, 1200]) {
        roster.receive({
          'type': 'devices',
          'activeDeviceId': 'tv',
          'devices': [
            {
              'deviceId': 'tv',
              'playback': t.presence(
                1000,
                includeQueue: now == 1100,
              )['playback'],
            },
          ],
        }, now);
      }
      final state = roster.devices.single['playback'];
      expect(state['queue'], hasLength(100));
      expect(state['receivedAt'], 1100);
      expect(() => decodeMessage('[]'), throwsFormatException);
    },
  );
  test(
    'Room REST is anonymous, Play On is dormant signed out and tickets stay opaque',
    () async {
      final calls = <RequestOptions>[];
      final cloud = Cloud(
        stub((o) {
          calls.add(o);
          return (
            200,
            switch (o.uri.path) {
              '/v1/auth/login' => {
                'user': {'id': 'person'},
                'accessToken': 'a',
                'refreshToken': 'r',
              },
              '/v1/devices/ticket' => {
                'wsUrl': 'wss://relay.example/path?ticket=abc%2Bdef',
                'deviceId': 'sign-in',
              },
              _ => {'code': 'ABC234'},
            },
          );
        }),
        Vault(),
        'https://cloud.example',
        deviceId: 'id',
        deviceName: 'Laptop',
        platform: 'desktop',
      );
      await expectLater(cloud.ticket(), throwsA(isA<CloudError>()));
      expect(calls, isEmpty);
      await cloud.login('a@example.com', 'test');
      expect(calls.first.data, {
        'email': 'a@example.com',
        'password': 'test',
        'deviceName': 'Laptop',
        'platform': 'desktop',
      });
      expect(
        (await cloud.ticket()).toString(),
        'wss://cloud.example/path?ticket=abc%2Bdef',
      );
      expect(cloud.relayId, 'sign-in');
      expect(calls.last.headers['Authorization'], 'Bearer a');
      expect(calls.last.data, {});
      await cloud.createRoom();
      expect(calls.last.data, {'mode': 'synced', 'guestsCanControl': true});
      expect(calls.last.headers['Authorization'], isNull);
      await cloud.inspectRoom('ABC234');
      expect(calls.last.uri.path, '/v1/together/rooms/ABC234');
      expect(() => cloudBase('http://cloud.example'), throwsFormatException);
    },
  );
  test(
    'Concurrent 401s rotate tokens once and sync retries one 409 with new revision',
    () async {
      final db = BreezeDb(NativeDatabase.memory());
      addTearDown(db.close);
      final puts = <Json>[];
      var refreshes = 0;
      final cloud = Cloud(
        stub((o) {
          final path = o.uri.path;
          if (path.endsWith('/login'))
            return (
              200,
              {
                'accessToken': 'first',
                'refreshToken': 'r',
                'user': {'id': 'u'},
              },
            );
          if (path.endsWith('/refresh')) {
            refreshes++;
            expect(o.data, {'refreshToken': 'r'});
            return (
              200,
              {
                'accessToken': 'second',
                'refreshToken': 'new',
                'user': {'id': 'u'},
              },
            );
          }
          if (o.headers['Authorization'] == 'Bearer first')
            return (401, {'error': 'expired'});
          expect(o.headers['Authorization'], 'Bearer second');
          if (o.method == 'GET')
            return (200, {'revision': 3, 'document': legacy['left']});
          puts.add(object(o.data));
          if (puts.length == 1)
            return (
              409,
              {'conflict': true, 'revision': 4, 'document': legacy['right']},
            );
          return (200, {'revision': 5});
        }),
        Vault(),
        'https://cloud.example',
        deviceId: 'dev',
        deviceName: 'Laptop',
        platform: 'desktop',
      );
      await cloud.login('test', 'test');
      await Future.wait([cloud.devices(), cloud.devices()]);
      expect(refreshes, 1);
      await LibrarySync(cloud, db).sync(3000);
      expect(puts.map((p) => p['baseRevision']), [3, 4]);
      expect(
        puts.last.keys,
        unorderedEquals(['baseRevision', 'document', 'deviceId', 'deviceName']),
      );
      expect(puts.last['deviceId'], 'dev');
      expect(puts.last['document']['schemaVersion'], 1);
      expect((await db.baseline('u'))!['serverRevision'], 5);
    },
  );
}
