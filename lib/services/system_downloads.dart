import 'package:flutter/services.dart';

/// State of one download in Android's system DownloadManager.
class SystemDownloadState {
  SystemDownloadState(Map<dynamic, dynamic> m)
    : id = (m['id'] as num).toInt(),
      status = m['status'] as String,
      downloaded = (m['downloaded'] as num?)?.toInt() ?? 0,
      total = (m['total'] as num?)?.toInt() ?? -1,
      reason = (m['reason'] as num?)?.toInt() ?? 0,
      path = m['path'] as String?;

  final int id;

  /// pending, running, paused, successful, failed, or missing (removed from
  /// the system list, e.g. cancelled from the notification).
  final String status;
  final int downloaded;
  final int total;
  final int reason;
  final String? path;

  bool get isSuccessful => status == 'successful';
  bool get isFinishedWithError => status == 'failed' || status == 'missing';
}

/// Dart side of SystemDownloads.kt (Android only).
class SystemDownloads {
  static const _channel = MethodChannel('yt_downloader/downloads');

  static Future<String> downloadsDir() async =>
      (await _channel.invokeMethod<String>('downloadsDir'))!;

  static Future<int> enqueue({
    required Uri url,
    required String title,
    required String description,
    required String fileName,
    required String mimeType,
    required bool public,
    Map<String, String> headers = const {},
  }) async {
    final id = await _channel.invokeMethod<num>('enqueue', {
      'url': url.toString(),
      'title': title,
      'description': description,
      'fileName': fileName,
      'mimeType': mimeType,
      'public': public,
      'headers': headers,
    });
    return id!.toInt();
  }

  static Future<Map<int, SystemDownloadState>> query(List<int> ids) async {
    final list = await _channel.invokeListMethod<Map<dynamic, dynamic>>(
      'query',
      {'ids': ids},
    );
    return {
      for (final m in list ?? const <Map<dynamic, dynamic>>[])
        (m['id'] as num).toInt(): SystemDownloadState(m),
    };
  }

  static Future<void> remove(List<int> ids) =>
      _channel.invokeMethod('remove', {'ids': ids});

  /// Makes a file written by the app show up in Gallery / music apps.
  static Future<void> scanFile(String path) =>
      _channel.invokeMethod('scanFile', {'path': path});
}
