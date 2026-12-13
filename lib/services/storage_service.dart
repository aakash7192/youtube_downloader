import 'dart:io';

import 'package:device_info_plus/device_info_plus.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:permission_handler/permission_handler.dart';

import 'system_downloads.dart';

/// Decides where finished files are saved.
///
/// * Android: the phone's public Download folder, so the files show up in the
///   Files app, Gallery and other apps. Falls back to the app's own folder.
/// * iOS: the app's Documents folder, which is visible in the Files app under
///   "On My iPhone › YT Downloader".
class StorageService {
  static const folderName = 'YT Downloader';
  Directory? _cached;

  Future<Directory> outputDirectory() async {
    if (_cached != null && await _cached!.exists()) return _cached!;
    Directory dir;
    if (Platform.isAndroid) {
      dir = await _androidDirectory();
    } else {
      dir = await getApplicationDocumentsDirectory();
    }
    await dir.create(recursive: true);
    return _cached = dir;
  }

  Future<Directory> _androidDirectory() async {
    final sdk = (await DeviceInfoPlugin().androidInfo).version.sdkInt;
    if (sdk < 29) {
      // Android 9 and older need the legacy storage permission.
      final status = await Permission.storage.request();
      if (!status.isGranted) return _androidFallback();
    }
    final publicDir = Directory(await SystemDownloads.downloadsDir());
    try {
      await publicDir.create(recursive: true);
      final probe = File(p.join(publicDir.path, '.probe'));
      await probe.writeAsString('ok');
      await probe.delete();
      return publicDir;
    } catch (_) {
      return _androidFallback();
    }
  }

  Future<Directory> _androidFallback() async =>
      (await getExternalStorageDirectory()) ??
      await getApplicationDocumentsDirectory();

  Future<Directory> tempDirectory() async {
    final dir = Directory(p.join((await getTemporaryDirectory()).path, 'dl'));
    await dir.create(recursive: true);
    return dir;
  }

  /// Returns a path in the output folder that does not exist yet.
  Future<String> uniquePath(String baseName, String extension) async {
    final dir = await outputDirectory();
    var candidate = p.join(dir.path, '$baseName.$extension');
    var i = 1;
    while (await File(candidate).exists()) {
      candidate = p.join(dir.path, '$baseName ($i).$extension');
      i++;
    }
    return candidate;
  }
}
