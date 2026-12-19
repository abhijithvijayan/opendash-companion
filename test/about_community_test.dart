import 'package:flutter_test/flutter_test.dart';
import 'package:opendash_companion/scooter/catalog_format.dart';
import 'package:opendash_companion/ui/about_screen.dart';

/// Where the project is found, in About: the community first once the list
/// names one, the two feeds as plain rows, and something for every name.
void main() {
  test("with no community named, the build's own two places", () {
    expect(followLinks(const {}).keys, ['youtube', 'instagram']);
  });

  test('the list\'s places are the ones shown, the community first', () {
    final listed = readLinks({
      'instagram': 'https://www.instagram.com/practical.overkill',
      'telegram': 'https://t.me/opendash_riders',
      'youtube': 'https://www.youtube.com/@PracticalOverkill',
      'elsewhere': 'https://example.com',
      'plain': 'http://t.me/x',
    });
    expect(followLinks(listed).keys, ['telegram', 'youtube', 'instagram']);
    expect(followLinks(listed).keys.first, kCommunityLink);
    expect(followTitle('telegram'), 'Join the community');
    expect(followSubtitle('telegram'), contains('Telegram'));
  });

  test('every place a build shows has a row to show it with', () {
    for (final name in kFollowLinkNames) {
      expect(followTitle(name), isNot(name), reason: name);
      expect(followSubtitle(name), isNotEmpty, reason: name);
    }
  });
}
