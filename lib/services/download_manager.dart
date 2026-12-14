import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:ffmpeg_kit_flutter_new_min/ffmpeg_kit.dart';
import 'package:ffmpeg_kit_flutter_new_min/return_code.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

import '../models/download_item.dart';
import '../utils/format.dart';
import 'storage_service.dart';
import 'system_downloads.dart';
import 'youtube_service.dart';

/// Runs downloads, tracks their progress and keeps the library of finished
/// files.
class DownloadManager extends ChangeNotifier {
  DownloadManager(this.youtube, this.storage);

  static const _prefsKey = 'library_v1';
  static const _jobsKey = 'system_jobs_v1';

  final YoutubeService youtube;
  final StorageService storage;

  final List<DownloadTask> tasks = [];
  final List<DownloadItem> library = [];

  /// Android downloads handed to the system DownloadManager, by task id.
  final Map<String, _SystemJob> _jobs = {};
  Timer? _poller;
  bool _polling = false;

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

    // Downloads that were running when the app was closed: the system kept
    // downloading them, so pick them up again.
    final rawJobs = prefs.getString(_jobsKey);
    if (rawJobs != null) {
      for (final m
          in (jsonDecode(rawJobs) as List).cast<Map<String, dynamic>>()) {
        final job = _SystemJob.fromJson(m);
        _jobs[job.taskId] = job;
        tasks.add(job.newTask());
      }
      _ensurePolling();
    }
    notifyListeners();
  }

  Future<void> _saveJobs() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _jobsKey,
      jsonEncode(_jobs.values.map((j) => j.toJson()).toList()),
    );
  }

  Future<void> _save() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _prefsKey,
      jsonEncode(library.map((e) => e.toJson()).toList()),
    );
  }

  Future<void> start(VideoMeta video, DownloadOption option) =>
      Platform.isAndroid
      ? _startSystem(video, option)
      : _startInApp(video, option);

  // ---------------------------------------------------------------- Android

  /// Hands the download to Android's DownloadManager: it shows a system
  /// notification, keeps going in the background and saves to Download/.
  Future<void> _startSystem(VideoMeta video, DownloadOption option) async {
    final id = '${video.id}_${DateTime.now().microsecondsSinceEpoch}';
    final baseName = sanitizeFileName(video.title);
    final job = _SystemJob(
      taskId: id,
      videoId: video.id,
      title: video.title,
      author: video.author,
      thumbnailUrl: video.thumbnailSmallUrl,
      label: option.title,
      isAudio: option.isAudio,
      merged: option.kind == OptionKind.merged,
      extension: option.extension,
      expectedBytes: option.sizeBytes,
      outPath: await storage.uniquePath(
        option.isAudio ? baseName : '$baseName (${option.title})',
        option.extension,
      ),
      systemIds: [],
    );
    final task = job.newTask();
    tasks.insert(0, task);
    notifyListeners();
    try {
      final headers = youtube.downloadHeaders(video.id);
      if (job.merged) {
        job.systemIds.add(
          await SystemDownloads.enqueue(
            url: YoutubeService.systemDownloadUrl(option.video!),
            title: '${video.title} (video)',
            description: 'YT Downloader · ${option.title}',
            fileName: '$id.video',
            mimeType: 'application/octet-stream',
            public: false,
            headers: headers,
          ),
        );
        job.systemIds.add(
          await SystemDownloads.enqueue(
            url: YoutubeService.systemDownloadUrl(option.audio!),
            title: '${video.title} (audio)',
            description: 'YT Downloader · ${option.title}',
            fileName: '$id.audio',
            mimeType: 'application/octet-stream',
            public: false,
            headers: headers,
          ),
        );
      } else {
        job.systemIds.add(
          await SystemDownloads.enqueue(
            url: YoutubeService.systemDownloadUrl(
              option.muxed ?? option.audio!,
            ),
            title: video.title,
            description: 'YT Downloader · ${option.title}',
            fileName: p.basename(job.outPath),
            mimeType: _mimeType(option),
            public: true,
            headers: headers,
          ),
        );
      }
      _jobs[id] = job;
      await _saveJobs();
      _ensurePolling();
    } catch (e) {
      if (job.systemIds.isNotEmpty) await SystemDownloads.remove(job.systemIds);
      task
        ..status = TaskStatus.failed
        ..error = e.toString();
      notifyListeners();
    }
  }

  static String _mimeType(DownloadOption o) => switch (o.extension) {
    'mp4' => 'video/mp4',
    'm4a' => 'audio/mp4',
    'webm' => o.isAudio ? 'audio/webm' : 'video/webm',
    'mkv' => 'video/x-matroska',
    _ => 'application/octet-stream',
  };

  void _ensurePolling() {
    _poller ??= Timer.periodic(const Duration(seconds: 1), (_) => _poll());
  }

  Future<void> _poll() async {
    if (_polling) return;
    if (_jobs.isEmpty) {
      _poller?.cancel();
      _poller = null;
      return;
    }
    _polling = true;
    try {
      final states = await SystemDownloads.query(
        _jobs.values.expand((j) => j.systemIds).toList(),
      );
      for (final job in _jobs.values.toList()) {
        if (job.finishing) continue;
        final task = _taskFor(job);
        final parts = [for (final id in job.systemIds) states[id]];
        if (parts.any((s) => s == null)) continue;
        final downloaded = parts.fold<int>(0, (a, s) => a + s!.downloaded);
        final total = parts.every((s) => s!.total > 0)
            ? parts.fold<int>(0, (a, s) => a + s!.total)
            : job.expectedBytes;
        task
          ..receivedBytes = downloaded
          ..totalBytes = total
          ..progress = total > 0 ? (downloaded / total).clamp(0, 1) : 0;

        final failed = parts.where((s) => s!.isFinishedWithError);
        if (failed.isNotEmpty) {
          await SystemDownloads.remove(job.systemIds);
          final f = failed.first!;
          if (f.status == 'missing' || task.cancelRequested) {
            task.status = TaskStatus.cancelled;
          } else if (f.reason >= 400 && f.reason < 600) {
            // YouTube refused the system download (usually HTTP 403).
            // Retry with the in-app downloader, which fetches in chunks the
            // way YouTube expects and gets fresh links if one expires.
            unawaited(_retryInApp(job, task, f.reason));
          } else {
            task
              ..status = TaskStatus.failed
              ..error = f.reason >= 400 && f.reason < 600
                  ? 'Download failed (HTTP ${f.reason})'
                  : 'Download failed (reason ${f.reason})';
          }
          _jobs.remove(job.taskId);
          await _saveJobs();
        } else if (parts.every((s) => s!.isSuccessful)) {
          job.finishing = true;
          unawaited(_finishSystemJob(job, task, parts.cast()));
        }
      }
    } catch (_) {
      // Try again on the next tick.
    } finally {
      _polling = false;
      notifyListeners();
    }
  }

  DownloadTask _taskFor(_SystemJob job) {
    for (final t in tasks) {
      if (t.id == job.taskId) return t;
    }
    final t = job.newTask();
    tasks.insert(0, t);
    return t;
  }

  Future<void> _finishSystemJob(
    _SystemJob job,
    DownloadTask task,
    List<SystemDownloadState> parts,
  ) async {
    try {
      var path = parts.first.path ?? job.outPath;
      if (job.merged) {
        task.status = TaskStatus.merging;
        notifyListeners();
        await _merge(
          parts[0].path!,
          parts[1].path!,
          job.outPath,
          job.extension,
        );
        path = job.outPath;
        await SystemDownloads.remove(job.systemIds); // deletes the parts
        await SystemDownloads.scanFile(path);
      }
      library.insert(0, job.toItem(path, await File(path).length()));
      await _save();
      task
        ..status = TaskStatus.done
        ..progress = 1;
    } catch (e) {
      if (job.merged) await SystemDownloads.remove(job.systemIds);
      task
        ..status = TaskStatus.failed
        ..error = e.toString();
    } finally {
      _jobs.remove(job.taskId);
      await _saveJobs();
      notifyListeners();
    }
  }

  Future<void> _retryInApp(
    _SystemJob job,
    DownloadTask failedTask,
    int httpCode,
  ) async {
    failedTask.error = 'HTTP $httpCode, retrying in the app…';
    notifyListeners();
    try {
      final details = await youtube.fetch(job.videoId);
      final kind = job.merged
          ? OptionKind.merged
          : (job.isAudio ? OptionKind.audio : OptionKind.muxed);
      final sameKind = details.options.where((o) => o.kind == kind);
      final option =
          sameKind.where((o) => o.title == job.label).firstOrNull ??
          sameKind.firstOrNull ??
          details.options.first;
      tasks.remove(failedTask);
      await _startInApp(details.video, option);
    } catch (e) {
      failedTask
        ..status = TaskStatus.failed
        ..error = 'Download failed (HTTP $httpCode); retry failed: $e';
      notifyListeners();
    }
  }

  // ------------------------------------------------------- in-app (and iOS)

  /// Downloads inside the app: used on iOS (no system download manager) and
  /// on Android when YouTube refuses a system download.
  Future<void> _startInApp(VideoMeta video, DownloadOption option) async {
    final id = '${video.id}_${DateTime.now().microsecondsSinceEpoch}';
    final task = DownloadTask(
      id: id,
      title: video.title,
      label: option.title,
      thumbnailUrl: video.thumbnailSmallUrl,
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
          videoId: video.id,
          title: video.title,
          author: video.author,
          thumbnailUrl: video.thumbnailSmallUrl,
          filePath: outPath,
          isAudio: option.isAudio,
          label: option.title,
          sizeBytes: size,
          createdAt: DateTime.now(),
        ),
      );
      if (Platform.isAndroid) await SystemDownloads.scanFile(outPath);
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
    final job = _jobs[task.id];
    if (job != null && !job.finishing) {
      // The next poll sees the parts as missing and marks the task cancelled.
      SystemDownloads.remove(job.systemIds);
    }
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

/// A download handed to Android's DownloadManager. Persisted so it can be
/// finished (added to the library, or merged) after the app restarts.
class _SystemJob {
  _SystemJob({
    required this.taskId,
    required this.videoId,
    required this.title,
    required this.author,
    required this.thumbnailUrl,
    required this.label,
    required this.isAudio,
    required this.merged,
    required this.extension,
    required this.expectedBytes,
    required this.outPath,
    required this.systemIds,
  });

  final String taskId;
  final String videoId;
  final String title;
  final String author;
  final String thumbnailUrl;
  final String label;
  final bool isAudio;
  final bool merged;
  final String extension;
  final int expectedBytes;

  /// Final file in Download/ (for merged jobs, written by ffmpeg).
  final String outPath;

  /// System download ids: one, or video + audio for merged jobs.
  final List<int> systemIds;
  bool finishing = false;

  DownloadTask newTask() => DownloadTask(
    id: taskId,
    title: title,
    label: label,
    thumbnailUrl: thumbnailUrl,
  )..totalBytes = expectedBytes;

  DownloadItem toItem(String path, int size) => DownloadItem(
    id: taskId,
    videoId: videoId,
    title: title,
    author: author,
    thumbnailUrl: thumbnailUrl,
    filePath: path,
    isAudio: isAudio,
    label: label,
    sizeBytes: size,
    createdAt: DateTime.now(),
  );

  Map<String, dynamic> toJson() => {
    'taskId': taskId,
    'videoId': videoId,
    'title': title,
    'author': author,
    'thumbnailUrl': thumbnailUrl,
    'label': label,
    'isAudio': isAudio,
    'merged': merged,
    'extension': extension,
    'expectedBytes': expectedBytes,
    'outPath': outPath,
    'systemIds': systemIds,
  };

  factory _SystemJob.fromJson(Map<String, dynamic> j) => _SystemJob(
    taskId: j['taskId'] as String,
    videoId: j['videoId'] as String,
    title: j['title'] as String,
    author: j['author'] as String,
    thumbnailUrl: j['thumbnailUrl'] as String,
    label: j['label'] as String,
    isAudio: j['isAudio'] as bool,
    merged: j['merged'] as bool,
    extension: j['extension'] as String,
    expectedBytes: j['expectedBytes'] as int,
    outPath: j['outPath'] as String,
    systemIds: (j['systemIds'] as List).cast<int>(),
  );
}
