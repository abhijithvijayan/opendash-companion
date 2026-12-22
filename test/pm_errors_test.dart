import 'package:flutter_test/flutter_test.dart';
import 'package:opendash_companion/scooter/pm_errors.dart';

void main() {
  test('different signing key', () {
    expect(explainInstallFailure('Install failed: Failure [INSTALL_FAILED_UPDATE_INCOMPATIBLE: Package in.abhijithvijayan.opendash signatures do not match]'),
        kInstallKeyDiffers);
  });
  test("a clone's helper holding OpenDash's permission", () {
    const raw = 'Failure [INSTALL_FAILED_DUPLICATE_PERMISSION: Package in.abhijithvijayan.opendash attempting to redeclare '
        'permission in.abhijithvijayan.opendash.permission.HELPER already owned by in.abhijithvijayan.opendash.helper]';
    expect(duplicatePermissionOwner(raw), 'in.abhijithvijayan.opendash.helper');
    expect(explainInstallFailure(raw), kForeignHelperBlocks);
    expect(explainInstallFailure('Failure [INSTALL_FAILED_DUPLICATE_PERMISSION: … already owned by com.example.clone]'), kPermissionTaken);
    expect(duplicatePermissionOwner('Failure [INSTALL_FAILED_VERSION_DOWNGRADE]'), isNull);
  });
  test('downgrade', () {
    expect(explainInstallFailure('Failure [INSTALL_FAILED_VERSION_DOWNGRADE]'), 'The scooter already has a newer build.');
  });
  test('storage', () {
    expect(explainInstallFailure('Failure [INSTALL_FAILED_INSUFFICIENT_STORAGE]'), 'The scooter is out of storage.');
  });
  test('damaged apk', () {
    expect(explainInstallFailure('Failure [INSTALL_PARSE_FAILED_NOT_APK: Failed to parse]'), 'The APK is damaged or not an app.');
  });
  test('unknown code is named', () {
    expect(explainInstallFailure('Failure [INSTALL_FAILED_ABORTED: User rejected]'), 'Install failed: INSTALL_FAILED_ABORTED');
  });
  test('no code: first line', () {
    expect(explainInstallFailure('something odd\nmore'), 'Install failed: something odd');
  });
  test('an installer that died gave no answer; one that refused did', () {
    expect(installAnswerLost('Install failed: cmd: Failure calling service package: Broken pipe (32)'), isTrue);
    expect(installAnswerLost("Install failed: cmd: Can't find service: package"), isTrue);
    expect(installAnswerLost('Install failed: '), isTrue);
    expect(installAnswerLost('Install failed: Failure [INSTALL_FAILED_VERSION_DOWNGRADE]'), isFalse);
    expect(installAnswerLost('Install failed: Failure [INSTALL_PARSE_FAILED_NOT_APK: Broken pipe]'), isFalse);
    expect(installAnswerLost('Install failed: Error: unknown option'), isFalse);
  });
}
