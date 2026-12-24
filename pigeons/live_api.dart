import 'package:pigeon/pigeon.dart';

// The live view's video: Kotlin reads scrcpy's stream over the adb
// connection and decodes it into a Flutter texture. When it runs, what is
// started on the head unit and how it is cleaned up are decided in Dart.
//
//   dart run pigeon --input pigeons/live_api.dart
@ConfigurePigeon(PigeonOptions(
  dartOut: 'lib/adb/live_api.g.dart',
  kotlinOut: 'android/app/src/main/kotlin/in/abhijithvijayan/opendash/companion/LiveApi.g.kt',
  kotlinOptions: KotlinOptions(package: '`in`.abhijithvijayan.opendash.companion', errorClassName: 'LiveApiError'),
  dartPackageName: 'opendash_companion',
))
class LiveStart {
  LiveStart(this.textureId, this.width, this.height);
  int textureId;
  int width;
  int height;
}

@HostApi()
abstract class LiveHostApi {
  /// Runs [serverCommand] in a shell on the head unit, connects to
  /// `localabstract:<socketName>` and answers once the first picture size is
  /// known. Fails with a short code: not_connected, no_server, codec,
  /// decoder, timeout or ended.
  @async
  LiveStart start(String serverCommand, String socketName);

  /// Closes the stream and the shell and frees the decoder and texture.
  void stop();
}

@FlutterApi()
abstract class LiveEvents {
  /// The head unit's picture changed size (it rotated, or the encoder restarted).
  void resized(int width, int height);

  /// The stream ended without [LiveHostApi.stop]: a short code, never content.
  void ended(String reason);
}
