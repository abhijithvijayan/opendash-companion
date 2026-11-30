// The catalogue file's format, shared with the companion: it keeps a
// verbatim copy of this file, so it imports nothing from OpenDash.

import 'dart:convert';

import 'package:cryptography/cryptography.dart';

/// Where the signed catalogue is published (`catalog.json`, with `catalog.json.sig`
/// beside it). A fork points it at its own.
const kCatalogUrl = String.fromEnvironment(
  'CATALOG_URL',
  defaultValue: 'https://abhijithvijayan.github.io/opendash/catalog/v1/catalog.json',
);

/// The Ed25519 public key a fetched catalogue must be signed with, as base64
/// of its 32 raw bytes. A fork sets its own. The private half signs the
/// file in .github/workflows/catalog.yml, which checks it against this line.
const kCatalogPublicKey = String.fromEnvironment('CATALOG_PUBLIC_KEY', defaultValue: 'ScWXCRct9cQ/jSX+j3wihxKxsMzxtMcyZkIURuHXmBA=');

/// The highest `schema` this build understands. A file with a higher one is
/// ignored: it says something an older build would get wrong.
const kCatalogMaxSchema = 1;

/// Entries the code reads by id. A catalogue may hide them but not drop them.
const kRequiredCatalogIds = {'carplay', 'maps', 'ota-shield'};

/// The apps of the last OpenDash that carried its list in the code. One
/// updating from it has no entry of its own for an app it installed, so
/// these may be hidden, never removed: a rider who has one keeps its tile
/// and its updates.
const kLegacyCatalogIds = {
  'android-auto',
  'carplay',
  'brave',
  'browser',
  'maps',
  'newpipe',
  'weather',
  'localsend',
  'file-manager',
  'terminal',
  'ota-shield',
};

class CatalogDoc {
  const CatalogDoc({required this.schema, required this.issued, required this.apps});

  final int schema;

  /// A counter raised on every change, so an old signed copy can be told
  /// from a new one and not replayed.
  final int issued;

  /// The entries as they are in the file, unknown fields and all, in
  /// display order.
  final List<Map<String, Object?>> apps;
}

/// The catalogue in [json], or null if it is not one this build can read.
/// Fields it does not know are kept in [CatalogDoc.apps] and otherwise
/// ignored.
CatalogDoc? parseCatalog(String json, {int maxSchema = kCatalogMaxSchema}) {
  try {
    final doc = jsonDecode(json);
    if (doc is! Map<String, Object?>) return null;
    final schema = doc['schema'], issued = doc['issued'], apps = doc['apps'];
    if (schema is! int || issued is! int || apps is! List) return null;
    if (schema < 1 || schema > maxSchema || issued < 1) return null;
    final entries = <Map<String, Object?>>[];
    for (final a in apps) {
      if (a is! Map<String, Object?> || a['id'] is! String) return null;
      entries.add(a);
    }
    return CatalogDoc(schema: schema, issued: issued, apps: entries);
  } on FormatException {
    return null;
  }
}

/// Whether [bytes] are signed by [publicKeyB64] with [signatureB64] (raw
/// Ed25519, base64, as `openssl pkeyutl -sign -rawin` writes it). False on
/// anything that cannot be read.
Future<bool> verifyCatalog(List<int> bytes, String signatureB64, String publicKeyB64) async {
  try {
    final key = SimplePublicKey(base64.decode(publicKeyB64.trim()), type: KeyPairType.ed25519);
    final signature = Signature(base64.decode(signatureB64.trim()), publicKey: key);
    return await Ed25519().verify(bytes, signature: signature);
  } catch (_) {
    return false;
  }
}

/// Whether [fresh] is at least as new as the copy already held, so an old
/// signed file cannot bring back what a newer one removed.
bool notOlder(CatalogDoc fresh, int floor) => fresh.issued >= floor;
