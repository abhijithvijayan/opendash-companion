import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';

/// A file the rider picks, read whole when it is at most [max] bytes. The
/// picker's copy in this app's cache is removed after; the rider's own file
/// is never touched. Null when nothing was picked; [tooBig] when it was over.
Future<({Uint8List? bytes, String? name, bool tooBig, String? error})?> pickFileBytes({required FileType type, required int max}) async {
  try {
    final picked = await FilePicker.platform.pickFiles(type: type, withReadStream: true);
    final f = picked?.files.singleOrNull;
    if (f == null) return null;
    if (f.size > max) return (bytes: null, name: f.name, tooBig: true, error: null);

    if (f.bytes case final bytes?) {
      if (bytes.length > max) return (bytes: null, name: f.name, tooBig: true, error: null);
      return (bytes: bytes, name: f.name, tooBig: false, error: null);
    }
    if (f.path case final path?) {
      try {
        final file = File(path);
        if (await file.length() > max) return (bytes: null, name: f.name, tooBig: true, error: null);
        return (bytes: await file.readAsBytes(), name: f.name, tooBig: false, error: null);
      } on FileSystemException {
        // Some Android document providers give a result without a readable
        // cache path. Use the picker's stream below in that case.
      }
    }
    if (f.readStream case final stream?) {
      final data = BytesBuilder(copy: false);
      await for (final chunk in stream) {
        if (data.length + chunk.length > max) return (bytes: null, name: f.name, tooBig: true, error: null);
        data.add(chunk);
      }
      return (bytes: data.takeBytes(), name: f.name, tooBig: false, error: null);
    }
    return (bytes: null, name: f.name, tooBig: false, error: 'The selected file could not be read. Try saving it on the phone first.');
  } catch (_) {
    return (bytes: null, name: null, tooBig: false, error: 'The file picker could not open that file. Try again.');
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
