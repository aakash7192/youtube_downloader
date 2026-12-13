import 'dart:convert';
import 'dart:io';

import 'package:ffmpeg_kit_flutter_new_min/ffmpeg_kit.dart';
import 'package:ffmpeg_kit_flutter_new_min/return_code.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:youtube_explode_dart/youtube_explode_dart.dart';

import '../models/download_item.dart';
import '../utils/format.dart';
import 'storage_service.dart';
import 'youtube_service.dart';

/// Runs downloads, tracks their progress and keeps the library of finished
/// files.
class DownloadManager extends ChangeNotifier {
  DownloadManager(this.youtube, this.storage);

  static const _prefsKey = 'library_v1';

  final YoutubeService youtube;
  final StorageService storage;

  final List<DownloadTask> tasks = [];
  final List<DownloadItem> library = [];

  Future<void> load() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_prefsKey);
    if (raw != null) {
      final list = (jsonDecode(raw) as List).cast<Map<String, dynamic>>();
      library
        ..clear()
        ..addAll(list.map(DownloadItem.fromJson));
    }
    // Drop entries whose file was deleted outside the app.
    library.removeWhere((item) => !File(item.filePath).existsSync());
    notifyListeners();
  }

  Future<void> _save() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _prefsKey,
      jsonEncode(library.map((e) => e.toJson()).toList()),
    );
  }

  Future<void> start(Video video, DownloadOption option) async {
    final id = '${video.id.value}_${DateTime.now().microsecondsSinceEpoch}';
    final task = DownloadTask(
      id: id,
      title: video.title,
      label: option.title,
      thumbnailUrl: video.thumbnails.mediumResUrl,
    )..totalBytes = option.sizeBytes;
    tasks.insert(0, task);
    notifyListeners();

    final temps = <File>[];
    try {
      final tempDir = await storage.tempDirectory();
      final baseName = sanitizeFileName(video.title);
      final outPath = await storage.uniquePath(
        option.isAudio ? baseName : '$baseName (${option.title})',
        option.extension,
      );

      void onBytes(int n) {
        task.receivedBytes += n;
        if (task.totalBytes > 0) {
          task.progress = (task.receivedBytes / task.totalBytes).clamp(0, 1);
        }
        notifyListeners();
      }

      bool cancelled() => task.cancelRequested;

      bool ok;
      if (option.kind == OptionKind.merged) {
        final vFile = File(p.join(tempDir.path, '$id.video'));
        final aFile = File(p.join(tempDir.path, '$id.audio'));
        temps.addAll([vFile, aFile]);
        ok =
            await youtube.downloadStream(
              option.video!,
              vFile,
              onBytes: onBytes,
              isCancelled: cancelled,
            ) &&
            await youtube.downloadStream(
              option.audio!,
              aFile,
              onBytes: onBytes,
              isCancelled: cancelled,
            );
        if (ok) {
          task.status = TaskStatus.merging;
          notifyListeners();
          await _merge(vFile.path, aFile.path, outPath, option.extension);
        }
      } else {
        final stream = option.muxed ?? option.audio!;
        final tmp = File(p.join(tempDir.path, '$id.part'));
        temps.add(tmp);
        ok = await youtube.downloadStream(
          stream,
          tmp,
          onBytes: onBytes,
          isCancelled: cancelled,
        );
        if (ok) await _moveFile(tmp, outPath);
      }

      if (!ok) {
        task.status = TaskStatus.cancelled;
        notifyListeners();
        return;
      }

      final size = await File(outPath).length();
      library.insert(
        0,
        DownloadItem(
          id: id,
          videoId: video.id.value,
          title: video.title,
          author: video.author,
          thumbnailUrl: video.thumbnails.mediumResUrl,
          filePath: outPath,
          isAudio: option.isAudio,
          label: option.title,
          sizeBytes: size,
          createdAt: DateTime.now(),
        ),
      );
      await _save();
      task
        ..status = TaskStatus.done
        ..progress = 1;
    } catch (e) {
      task
        ..status = TaskStatus.failed
        ..error = e.toString();
    } finally {
      for (final f in temps) {
        if (await f.exists()) await f.delete();
      }
      notifyListeners();
    }
  }

  Future<void> _merge(
    String videoPath,
    String audioPath,
    String outPath,
    String ext,
  ) async {
    final session = await FFmpegKit.executeWithArguments([
      '-y',
      '-i',
      videoPath,
      '-i',
      audioPath,
      '-map',
      '0:v:0',
      '-map',
      '1:a:0',
      '-c',
      'copy',
      if (ext == 'mp4') ...['-movflags', '+faststart'],
      outPath,
    ]);
    final code = await session.getReturnCode();
    if (!ReturnCode.isSuccess(code)) {
      final logs = await session.getAllLogsAsString() ?? '';
      final out = File(outPath);
      if (await out.exists()) await out.delete();
      final tail = logs.length > 400 ? logs.substring(logs.length - 400) : logs;
      throw Exception('Merging failed (code ${code?.getValue()}): $tail');
    }
  }

  /// Moves [from] to [to]; copies when they live on different filesystems.
  Future<void> _moveFile(File from, String to) async {
    try {
      await from.rename(to);
    } on FileSystemException {
      await from.copy(to);
      await from.delete();
    }
  }

  void cancel(DownloadTask task) {
    task.cancelRequested = true;
    notifyListeners();
  }

  void dismiss(DownloadTask task) {
    tasks.remove(task);
    notifyListeners();
  }

  void clearFinished() {
    tasks.removeWhere((t) => !t.isActive);
    notifyListeners();
  }

  Future<void> delete(DownloadItem item) async {
    final file = File(item.filePath);
    if (await file.exists()) await file.delete();
    library.remove(item);
    await _save();
    notifyListeners();
  }
}
