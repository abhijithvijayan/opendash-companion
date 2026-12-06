import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opendash_companion/adb/adb.dart';
import 'package:opendash_companion/adb/adb_api.g.dart';

class _StubApi implements AdbHostApi {
  _StubApi(this.reply);
  final ProvisionReply reply;

  @override
  Future<ProvisionReply> provision(String host) async => reply;

  ConnectReply? connectReply;
  Object? shellError;

  @override
  Future<ConnectReply> connect(String host, int port) async => connectReply!;

  @override
  Future<ShellReply> shell(String command) async => throw shellError!;

  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError('${invocation.memberName}');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('provision maps the reply outcome string to the enum', () async {
    for (final (s, e) in [
      ('ok', ProvisionOutcome.ok),
      ('unimplemented', ProvisionOutcome.unimplemented),
      ('unreachable', ProvisionOutcome.unreachable),
      ('failed', ProvisionOutcome.failed),
      ('???', ProvisionOutcome.failed),
    ]) {
      final adb = PigeonAdb(api: _StubApi(ProvisionReply(outcome: s)));
      expect(await adb.provision('h'), (e, null));
    }
  });

  test('connect maps the outcome, and only "unauthorized" is unauthorised', () async {
    for (final (s, e) in [
      ('ok', ConnectOutcome.ok),
      ('unauthorized', ConnectOutcome.unauthorized),
      ('busy', ConnectOutcome.busy),
      ('unreachable', ConnectOutcome.unreachable),
      ('???', ConnectOutcome.unreachable),
    ]) {
      final adb = PigeonAdb(api: _StubApi(ProvisionReply(outcome: 'ok'))..connectReply = ConnectReply(outcome: s, detail: 'handshake: x'));
      expect(await adb.connect('h'), e);
      expect(adb.connectDetail, 'handshake: x');
    }
  });

  test('a failed line keeps what the adb layer said for the log, and a link that was never there says so', () async {
    final api = _StubApi(ProvisionReply(outcome: 'ok'));
    final adb = PigeonAdb(api: api);
    api.shellError = PlatformException(code: 'connection_lost', message: 'SocketTimeoutException: timeout');
    await expectLater(
      adb.shell('x'),
      throwsA(isA<AdbFailure>()
          .having((e) => e.message, 'message', 'Lost the connection to the scooter.')
          .having((e) => e.cause, 'cause', 'connection_lost: SocketTimeoutException: timeout')
          .having((e) => e.linkWasUp, 'linkWasUp', isTrue)),
    );
    api.shellError = PlatformException(code: 'not_connected', message: 'Not connected');
    await expectLater(adb.shell('x'), throwsA(isA<AdbFailure>().having((e) => e.linkWasUp, 'linkWasUp', isFalse)));
  });

  test('a stalled transfer reaches the install step as a lost link whose cause starts with "stalled"', () async {
    final api = _StubApi(ProvisionReply(outcome: 'ok'));
    final adb = PigeonAdb(api: api);
    api.shellError = PlatformException(code: 'stalled', message: 'no data moved for 30 s');
    await expectLater(
      adb.shell('x'),
      throwsA(isA<AdbFailure>()
          .having((e) => e.cause, 'cause', 'stalled: no data moved for 30 s')
          .having((e) => e.linkWasUp, 'linkWasUp', isTrue)),
    );
  });
}
