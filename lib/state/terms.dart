import 'dart:convert';

/// Raised whenever [termsText] changes. OpenDash carries the same number and
/// text (its `lib/state/terms.dart`) and takes an acceptance handed to it
/// (`terms-pending.json`) only for its own version or a later one, so the
/// two change together.
const kTermsVersion = 1;

const termsTitle = 'Terms of use';

const termsText = [
  'OpenDash and OpenDash Companion are independent, free and open-source community projects. They are not made, endorsed, sponsored or supported by Ola Electric Mobility Ltd. or any of its affiliates.',
  'They are provided as is, without warranty of any kind, express or implied, including any warranty that they are fit for a particular purpose. You use them entirely at your own risk.',
  'OpenDash replaces your scooter\'s dashboard. What it shows can be wrong, late or missing. Keep your eyes on the road, ride within the law, and never rely on it for anything your safety depends on. If anything looks wrong, stop and use the stock dashboard.',
  'Installing OpenDash needs access to the head unit that the manufacturer does not offer. That, or running a third-party dashboard, may void your warranty, and the manufacturer or its service centres may refuse support while it is installed.',
  'Use them only on a scooter you own, or with its owner\'s permission.',
  'To the fullest extent the law allows, their authors and contributors are not liable for any damage to your scooter or other property, injury, loss, fine, or any other consequence of installing or using them.',
  'They are free software under the GNU General Public License, version 3 or later, which applies in full.',
  'These terms can change with an update. You will be asked to accept them again when they do.',
];

String termsPayload() => jsonEncode({'v': 1, 'terms': kTermsVersion, 'from': 'companion'});
