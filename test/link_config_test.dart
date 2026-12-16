import 'package:flutter_test/flutter_test.dart';
import 'package:opendash_companion/link/link_config.dart';

void main() {
  group('LinkConfig.parse', () {
    test('reads a well-formed control-plane response', () {
      final cfg = LinkConfig.parse(
        '{"v":1,"serverTime":123,"ttlSec":3600,"rotationId":"cfg-7",'
        '"transport":"masque","endpoints":["a.example","b.example"],"params":{"mtu":1280}}',
      );
      expect(cfg, isNotNull);
      expect(cfg!.rotationId, 'cfg-7');
      expect(cfg.ttlSec, 3600);
      expect(cfg.transport, 'masque');
      expect(cfg.endpoints, ['a.example', 'b.example']);
      expect(cfg.params['mtu'], 1280);
      expect(cfg.usable, isTrue);
    });

    test('an empty endpoint list parses but is not usable (kill switch)', () {
      final cfg = LinkConfig.parse('{"v":1,"ttlSec":3600,"rotationId":"off","transport":"masque","endpoints":[]}');
      expect(cfg, isNotNull);
      expect(cfg!.usable, isFalse);
    });

    test('returns null on malformed JSON', () {
      expect(LinkConfig.parse('not json'), isNull);
    });

    test('returns null when a required field is missing or the wrong type', () {
      expect(LinkConfig.parse('{"ttlSec":3600,"transport":"masque","endpoints":[]}'), isNull, reason: 'no rotationId');
      expect(LinkConfig.parse('{"rotationId":"x","transport":"masque","endpoints":[]}'), isNull, reason: 'no ttlSec');
      expect(LinkConfig.parse('{"rotationId":"x","ttlSec":0,"transport":"masque","endpoints":[]}'), isNull, reason: 'ttlSec<=0');
      expect(LinkConfig.parse('{"rotationId":"x","ttlSec":1,"transport":"masque","endpoints":[1]}'), isNull, reason: 'non-string endpoint');
    });

    test('round-trips through toJson', () {
      final cfg = LinkConfig.parse(
        '{"v":1,"ttlSec":60,"rotationId":"r","transport":"masque","endpoints":["e"],"params":{"k":"v"}}',
      )!;
      final again = LinkConfig.fromJson(cfg.toJson());
      expect(again!.rotationId, 'r');
      expect(again.endpoints, ['e']);
      expect(again.params['k'], 'v');
    });
  });
}
