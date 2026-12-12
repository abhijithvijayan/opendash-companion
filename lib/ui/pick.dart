import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';

typedef PickedBytes = ({Uint8List? bytes, String? name, bool tooBig, String? error});

/// A file the rider picks, read whole when it is at most [max] bytes. The
/// picker's copy in this app's cache is removed after; the rider's own file
/// is never touched. Null when nothing was picked; [tooBig] when it was over.
Future<PickedBytes?> pickFileBytes({required FileType type, required int max, List<String>? allowedExtensions}) async {
  try {
    final picked = await FilePicker.platform.pickFiles(type: type, allowedExtensions: allowedExtensions, withReadStream: true);
    final f = picked?.files.singleOrNull;
    if (f == null) return null;
    return await _read(f, max);
  } catch (_) {
    return (bytes: null, name: null, tooBig: false, error: 'The file picker could not open that file. Try again.');
  } finally {
    try {
      await FilePicker.platform.clearTemporaryFiles();
    } catch (_) {}
  }
}

/// Pictures the rider picks, at most [count] of them, each read as
/// [pickFileBytes] reads one. Null when nothing was picked.
Future<({List<PickedBytes> files, int over})?> pickPictureFiles({required int count, required int max}) async {
  try {
    final picked = await FilePicker.platform.pickFiles(type: FileType.image, allowMultiple: true, withReadStream: true);
    final files = picked?.files;
    if (files == null || files.isEmpty) return null;
    return (
      files: [for (final f in files.take(count)) await _read(f, max)],
      over: files.length > count ? files.length - count : 0,
    );
  } catch (_) {
    return (files: [(bytes: null, name: null, tooBig: false, error: 'The file picker could not open those pictures. Try again.')], over: 0);
  } finally {
    try {
      await FilePicker.platform.clearTemporaryFiles();
    } catch (_) {}
  }
}

/// A folder the rider picks, as a path; null when none was.
Future<String?> pickFolderPath() async {
  try {
    return await FilePicker.platform.getDirectoryPath(dialogTitle: 'Choose a folder of pictures');
  } catch (_) {
    return null;
  }
}

Future<PickedBytes> _read(PlatformFile f, int max) async {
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
}

/// Offers [bytes] to be saved as [fileName] where the rider chooses; true when saved.
Future<bool> saveFileBytes(String fileName, Uint8List bytes) async {
  try {
    return await FilePicker.platform.saveFile(dialogTitle: 'Save the theme file', fileName: fileName, bytes: bytes) != null;
  } catch (_) {
    return false;
  }
}
