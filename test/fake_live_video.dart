import 'package:opendash_companion/scooter/live_view.dart';

/// Records what the live view asks of the decoder; [failWith] makes start fail.
class FakeLiveVideo implements LiveVideo {
  final List<String> log = [];
  LiveFailure? failWith;
  void Function(int width, int height)? resizedTo;
  void Function(String reason)? endedWith;

  @override
  set onResized(void Function(int width, int height)? f) => resizedTo = f;
  @override
  set onEnded(void Function(String reason)? f) => endedWith = f;

  @override
  Future<LiveFrame> start(String serverCommand, String socketName) async {
    log.add('start $socketName');
    if (failWith != null) throw failWith!;
    return const LiveFrame(7, 848, 512);
  }

  @override
  Future<void> stop() async => log.add('stop');
}
