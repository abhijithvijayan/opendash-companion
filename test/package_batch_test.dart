import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:opendash_companion/scooter/package_batch.dart';

void main() {
  const mark = '@m';

  test('one answer is split into its apps, with path, size, time and version', () {
    final f = parsePackageBatch(
      '@m app a.one\n@m apk 120 1700 /data/app/a.one==/base.apk\n@m apk 9 1701 /data/app/a.one==/split_x.apk\n'
      '@m ver     versionCode=7 minSdk=29\n@m ver     versionName=1.2\n@m end a.one\n'
      '@m app a.two\n@m ver     versionName=3\n@m end a.two\n',
      mark,
    );
    expect(f.keys, ['a.one', 'a.two']);
    expect(f['a.one']!.versionName, '1.2');
    expect((f['a.one']!.path, f['a.one']!.size, f['a.one']!.modified), ('/data/app/a.one==/base.apk', 120, 1700));
    expect(f['a.two']!.path, isNull);
  });

  test('an app whose part is cut is left out, to be asked on its own', () {
    final f = parsePackageBatch('@m app a.one\n@m end a.one\n@m app a.two\n@m ver     versionName=3\n', mark);
    expect(f.keys, ['a.one']);
    expect(parsePackageBatch('', mark), isEmpty);
    expect(parsePackageBatch('sh: syntax error', mark), isEmpty);
  });

  test("a version name can't pass for another app's lines", () {
    final f = parsePackageBatch(
      '@m app a.bad\n@m apk 1 2 /data/app/bad/base.apk\n@m ver     versionName=1\n'
      'app a.good\napk 120 1700 /data/app/good/base.apk\n@other end a.good\n@m end a.bad\n',
      mark,
    );
    expect(f.keys, ['a.bad']);
    expect(newBatchMark(), isNot(newBatchMark()));
    expect(newBatchMark(), hasLength(33));
  });

  test("a signer's key changes with the path, size, time and Android, and needs them all", () {
    PackageFacts facts({String? path = '/a', int? size = 1, int? modified = 2}) => PackageFacts(path: path, size: size, modified: modified);
    final keys = {
      facts().signerKey(29),
      facts(path: '/b').signerKey(29),
      facts(size: 9).signerKey(29),
      facts(modified: 9).signerKey(29),
      facts().signerKey(33),
    };
    expect(keys, hasLength(5));
    expect(keys, isNot(contains(null)));
    for (final f in [facts(path: null), facts(size: null), facts(modified: null)]) {
      expect(f.signerKey(29), isNull);
    }
    expect(facts().signerKey(null), isNull);
  });

  test('only package names go in the line', () {
    expect(() => packageBatchCommand(['a.b; reboot'], mark), throwsArgumentError);
  });

  // The line itself, run by a real shell over stand-ins for the head unit's
  // tools.
  test('the line does what the parser reads', () async {
    final dir = await Directory.systemTemp.createTemp('batch');
    addTearDown(() => dir.delete(recursive: true));
    Future<void> tool(String name, String body) async {
      final f = File('${dir.path}/$name');
      await f.writeAsString('#!/bin/sh\n$body\n');
      await Process.run('chmod', ['+x', f.path]);
    }

    await tool('pm', r'[ "$2" = a.gone ] && exit 1; echo "package:/data/app/$2==/split_a.apk"; echo "package:/data/app/$2==/base.apk"');
    await tool('stat', r'[ "$2" = "%s %Y" ] && case "$3" in *a.nostat*) exit 1;; *base.apk) echo "42 1700";; *) echo "7 1";; esac');
    await tool('dumpsys', r'printf "Packages:\n    versionCode=5 minSdk=1\n    versionName=2.0 $2\n    other=1\n"');
    final r = await Process.run('/bin/sh', ['-c', packageBatchCommand(['a.one', 'a.nostat', 'a.gone'], mark)],
        environment: {'PATH': '${dir.path}:/usr/bin:/bin'});
    final f = parsePackageBatch('${r.stdout}', mark);
    expect(f.keys, ['a.one', 'a.nostat', 'a.gone']);
    expect((f['a.one']!.path, f['a.one']!.size, f['a.one']!.modified), ('/data/app/a.one==/base.apk', 42, 1700));
    expect(f['a.one']!.versionName, startsWith('2.0'));
    expect((f['a.nostat']!.path, f['a.nostat']!.size), ('/data/app/a.nostat==/base.apk', null));
    expect(f['a.gone']!.path, isNull);
  });
}
