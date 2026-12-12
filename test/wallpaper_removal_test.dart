import 'package:flutter_test/flutter_test.dart';
import 'package:opendash_companion/scooter/ids.dart';
import 'package:opendash_companion/scooter/known_apps.dart';
import 'package:opendash_companion/scooter/operations.dart';
import 'package:opendash_companion/scooter/parse.dart';
import 'package:opendash_companion/ui/theme_send.dart';

ScooterStatus _status(int build, {SignerCheck signer = SignerCheck.genuine, int? receipts = 1}) => ScooterStatus(
  isOlaHeadUnit: true,
  openDashBuild: build,
  otherApps: [OtherApp(kOpenDashPackage, '0.6.0', isOpenDash: true, signer: signer)],
  accepts: OpenDashAccepts(auto: false, installed: build, skipped: 0, themeReceipts: receipts),
);

void main() {
  test('removing an old wallpaper is offered only to an OpenDash that does it', () {
    expect(offersWallpaperRemoval(_status(kOpenDashPictureRemoveBuild)), isTrue);
    expect(offersWallpaperRemoval(_status(kOpenDashPictureRemoveBuild - 1)), isFalse);
    expect(offersWallpaperRemoval(_status(kOpenDashPictureRemoveBuild, signer: SignerCheck.mismatch)), isFalse);
    expect(offersWallpaperRemoval(_status(kOpenDashPictureRemoveBuild, receipts: null)), isFalse);
    expect(offersWallpaperRemoval(null), isFalse);
  });
}
