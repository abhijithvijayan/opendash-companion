import 'dart:convert';
import 'dart:io';

import 'package:grpc/grpc.dart';

import 'ids.dart';

/// One answer of the head unit's diagnostics service: whether the command
/// ran, and what it printed.
typedef DiagReply = ({bool ok, String message});

/// The service could not be reached, or does not run commands (a reduced
/// server answers UNIMPLEMENTED). [reason] is a gRPC code name, for the log.
class DiagnosticsUnavailable implements Exception {
  const DiagnosticsUnavailable(this.reason);
  final String reason;
}

/// The head unit's own root diagnostics service (`ExecuteADBCommand`, port
/// [kDiagnosticsPort]): runs one command, split at spaces, with no shell.
abstract class DiagnosticsShell {
  /// Throws [DiagnosticsUnavailable] when the service doesn't answer.
  Future<DiagReply> run(String command);
  Future<void> close();
}

class GrpcDiagnostics extends Client implements DiagnosticsShell {
  GrpcDiagnostics._(this._channel) : super(_channel);

  factory GrpcDiagnostics(String host, {Duration perCommand = const Duration(seconds: 10)}) =>
      GrpcDiagnostics._(ClientChannel(
        InternetAddress.tryParse(host) ?? host,
        port: kDiagnosticsPort,
        options: ChannelOptions(
          credentials: const ChannelCredentials.insecure(),
          idleTimeout: const Duration(seconds: 1),
          connectTimeout: perCommand,
        ),
      ))
        .._perCommand = perCommand;

  final ClientChannel _channel;
  Duration _perCommand = const Duration(seconds: 10);

  static final _execute = ClientMethod<List<int>, DiagReply>(
    '/wifican.WifiCanRpc/ExecuteADBCommand',
    (cmd) => cmd,
    decodeDiagReply,
  );

  @override
  Future<DiagReply> run(String command) async {
    try {
      return await $createUnaryCall(_execute, encodeDiagCommand(command), options: CallOptions(timeout: _perCommand));
    } on GrpcError catch (e) {
      throw DiagnosticsUnavailable(e.codeName);
    }
  }

  @override
  Future<void> close() => _channel.shutdown();
}

/// `Command{string cmd_msg = 1}`.
List<int> encodeDiagCommand(String cmd) {
  final bytes = utf8.encode(cmd);
  return [0x0a, ..._varint(bytes.length), ...bytes];
}

/// `Response{RespStatus status = 1; string status_msg = 2}`; status 1 is
/// success.
DiagReply decodeDiagReply(List<int> bytes) {
  var status = 0;
  var message = '';
  var i = 0;
  while (i < bytes.length) {
    final (tag, a) = _readVarint(bytes, i);
    if (a < 0) break;
    final field = tag >> 3, wire = tag & 7;
    if (wire == 0) {
      final (v, b) = _readVarint(bytes, a);
      if (b < 0) break;
      if (field == 1) status = v;
      i = b;
    } else if (wire == 2) {
      final (len, b) = _readVarint(bytes, a);
      if (b < 0 || b + len > bytes.length) break;
      if (field == 2) message = utf8.decode(bytes.sublist(b, b + len), allowMalformed: true);
      i = b + len;
    } else if (wire == 1) {
      i = a + 8;
    } else if (wire == 5) {
      i = a + 4;
    } else {
      break;
    }
  }
  return (ok: status == 1, message: message);
}

List<int> _varint(int value) {
  final out = <int>[];
  var v = value;
  while (v >= 0x80) {
    out.add((v & 0x7f) | 0x80);
    v >>= 7;
  }
  out.add(v);
  return out;
}

(int, int) _readVarint(List<int> bytes, int at) {
  var result = 0, shift = 0, i = at;
  while (i < bytes.length) {
    final b = bytes[i++];
    result |= (b & 0x7f) << shift;
    if (b & 0x80 == 0) return (result, i);
    shift += 7;
    if (shift > 63) return (0, -1);
  }
  return (0, -1);
}
