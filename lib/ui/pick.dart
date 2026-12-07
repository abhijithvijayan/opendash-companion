import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';

/// A file the rider picks, read whole when it is at most [max] bytes. The
/// picker's copy in this app's cache is removed after; the rider's own file
/// is never touched. Null when nothing was picked; [tooBig] when it was over.
Future<({Uint8List? bytes, String? name, bool tooBig})?> pickFileBytes({required FileType type, required int max}) async {
  try {
    final picked = await FilePicker.platform.pickFiles(type: type);
    final f = picked?.files.singleOrNull;
    final path = f?.path;
    if (f == null || path == null) return null;
    final file = File(path);
    if (await file.length() > max) return (bytes: null, name: f.name, tooBig: true);
    return (bytes: await file.readAsBytes(), name: f.name, tooBig: false);
  } catch (_) {
    return null;
  } finally {
    try {
      await FilePicker.platform.clearTemporaryFiles();
    } catch (_) {}
  }
}

/// Offers [bytes] to be saved as [fileName] where the rider chooses; true when saved.
Future<bool> saveFileBytes(String fileName, Uint8List bytes) async {
  try {
    return await FilePicker.platform.saveFile(dialogTitle: 'Save the theme file', fileName: fileName, bytes: bytes) != null;
  } catch (_) {
    return false;
  }
}
