import 'package:flutter_test/flutter_test.dart';
import 'package:opendash_companion/scooter/inbox_handoff.dart';

void main() {
  final request = 'a' * 32;
  final sha = 'b' * 64;

  test(
    'request ids are unique, fixed length, and safe for the handoff file',
    () {
      final ids = {for (var i = 0; i < 20; i++) newThemeRequestId()};
      expect(ids, hasLength(20));
      expect(ids.every((id) => RegExp(r'^[0-9a-f]{32}$').hasMatch(id)), isTrue);
    },
  );

  test('a receipt must match the request and a known protocol shape', () {
    final raw =
        '{"v":1,"request":"$request","kind":"packs","items":[{"sha256":"$sha","accepted":true,"state":"installed"}],"trial":"started","futureField":true}';
    final receipt = ThemeHandoffReceipt.parse(raw, request: request)!;
    expect(receipt.kind, 'packs');
    expect(receipt.items.single['sha256'], sha);
    expect(receipt.trial, 'started');
    expect(ThemeHandoffReceipt.parse(raw, request: 'c' * 32), isNull);
    expect(ThemeHandoffReceipt.parse(raw, request: 'not-an-id'), isNull);
    expect(
      ThemeHandoffReceipt.parse(
        raw.replaceFirst('"accepted":true', '"accepted":"yes"'),
        request: request,
      ),
      isNull,
    );
  });

  test('theme refusals carry the scooter reason into the operation warning', () {
    final receipt = ThemeHandoffReceipt.parse(
      '{"v":1,"request":"$request","kind":"packs","items":[{"sha256":"$sha","accepted":false,"reason":"Fails contrast under speed\\u202e"}],"trial":"not_started"}',
      request: request,
    )!;
    expect(
      packReceiptProblem(receipt, names: {sha: 'Dusk'}, tryIt: sha),
      'OpenDash refused Dusk: Fails contrast under speed',
    );
  });

  test('accepted themes distinguish an active trial from an installed theme', () {
    final receipt = ThemeHandoffReceipt.parse(
      '{"v":1,"request":"$request","kind":"packs","items":[{"sha256":"$sha","accepted":true,"state":"installed"}],"trial":"not_started"}',
      request: request,
    )!;
    expect(
      packReceiptProblem(receipt, names: {sha: 'Dusk'}, tryIt: sha),
      contains('could not start its trial'),
    );
    expect(
      packReceiptProblem(receipt, names: {sha: 'Dusk'}, tryIt: null),
      isNull,
    );
  });

  test('picture refusals name the failed surface', () {
    final receipt = ThemeHandoffReceipt.parse(
      '{"v":1,"request":"$request","kind":"picture","items":[{"part":"dash","accepted":false,"reason":"The picture fails contrast."}]}',
      request: request,
    )!;
    expect(
      pictureReceiptProblem(receipt, parts: ['dash']),
      'OpenDash refused your dashboard picture: The picture fails contrast.',
    );
  });
}
