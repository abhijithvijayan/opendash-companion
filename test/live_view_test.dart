import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opendash_companion/scooter/live_view.dart';

import 'fake_adb.dart';
import 'fake_live_video.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('liveStep', () {
    LiveStep step({bool wanted = true, bool parked = true, bool blocked = false, bool inBackground = false, bool running = false}) =>
        liveStep(wanted: wanted, parked: parked, blocked: blocked, inBackground: inBackground, running: running);

    test('starts only when wanted, parked, free and in front', () {
      expect(step(), LiveStep.start);
      expect(step(wanted: false), LiveStep.keep);
      expect(step(parked: false), LiveStep.keep);
      expect(step(blocked: true), LiveStep.keep);
      expect(step(inBackground: true), LiveStep.keep);
      expect(step(running: true), LiveStep.keep);
    });

    test('stops on any of them going away', () {
      expect(step(running: true, wanted: false), LiveStep.stop);
      expect(step(running: true, parked: false), LiveStep.stop);
      expect(step(running: true, blocked: true), LiveStep.stop);
      expect(step(running: true, inBackground: true), LiveStep.stop);
    });
  });

  test('the bundled server is the released one', () async {
    final data = await rootBundle.load(kScrcpyAsset);
    expect(sha256.convert(data.buffer.asUint8List()).toString(), kScrcpySha256);
  });

  test('the server is started view only, matching its version', () {
    final cmd = liveServerCommand('0badc0de');
    expect(cmd, startsWith('CLASSPATH=$kLiveJar app_process / com.genymobile.scrcpy.Server $kScrcpyVersion '));
    for (final opt in [
      'scid=0badc0de',
      'control=false',
      'audio=false',
      'tunnel_forward=true',
      'video_codec=h264',
      'max_size=854',
      'video_bit_rate=2000000',
      'max_fps=30',
      'power_on=false',
      'send_frame_meta=true',
      'send_device_meta=false',
    ]) {
      expect(cmd.split(' '), contains(opt));
    }
    expect(liveSocketName('0badc0de'), 'scrcpy_0badc0de');
  });

  group('LiveView', () {
    late FakeAdb adb;
    late FakeLiveVideo video;
    late List<String> logged;

    LiveView make({Future<ByteData> Function()? loadServer}) => LiveView(
      adb: adb,
      video: video,
      log: logged.add,
      loadServer: loadServer,
      random: Random(1),
    );

    setUp(() {
      adb = FakeAdb();
      video = FakeLiveVideo();
      logged = [];
    });

    test('start pushes the server, starts it; stop kills it and removes the file', () async {
      final lv = make();
      final frame = await lv.start();
      expect(frame.textureId, 7);
      expect(adb.log.first, kLiveCleanup);
      expect(adb.pushed.keys, [kLiveJar]);
      expect(sha256.convert(adb.pushedBytes[kLiveJar]!).toString(), kScrcpySha256);
      expect(video.log.single, startsWith('start scrcpy_'));
      expect(logged, ['live view: started 848x512']);

      adb.log.clear();
      await lv.stop('turned off');
      expect(video.log.last, 'stop');
      expect(adb.log, [kLiveCleanup]);
      expect(logged.last, 'live view: stopped (turned off)');

      // A second stop sends nothing.
      await lv.stop('again');
      expect(adb.log, [kLiveCleanup]);
    });

    test('a failed start is cleaned up and says why, in a word', () async {
      video.failWith = const LiveFailure('timeout');
      final lv = make();
      await expectLater(lv.start(), throwsA(isA<LiveFailure>().having((f) => f.code, 'code', 'timeout')));
      expect(video.log, [startsWith('start'), 'stop']);
      expect(adb.log.last, kLiveCleanup);
      expect(logged.single, 'live view: failed timeout');
    });

    test('a server that is not the released one is never pushed', () async {
      final lv = make(loadServer: () async => ByteData(16));
      await expectLater(lv.start(), throwsA(isA<LiveFailure>().having((f) => f.code, 'code', 'asset')));
      expect(adb.pushed, isEmpty);
      expect(video.log, isEmpty);
    });

    test('a stream that ends by itself still gets its cleanup', () async {
      final lv = make();
      await lv.start();
      adb.log.clear();
      await lv.ended('ended');
      expect(adb.log, [kLiveCleanup]);
      expect(logged.last, 'live view: ended (ended)');
      expect(video.log, isNot(contains('stop')));
    });

    test('a stop asked while starting runs after the start', () async {
      final lv = make();
      final started = lv.start();
      final stopped = lv.stop('background');
      await started;
      await stopped;
      expect(video.log, [startsWith('start'), 'stop']);
      expect(adb.log.last, kLiveCleanup);
    });
  });
}
