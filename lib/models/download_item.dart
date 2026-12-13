/// A finished download, persisted in the library.
class DownloadItem {
  DownloadItem({
    required this.id,
    required this.videoId,
    required this.title,
    required this.author,
    required this.thumbnailUrl,
    required this.filePath,
    required this.isAudio,
    required this.label,
    required this.sizeBytes,
    required this.createdAt,
  });

  final String id;
  final String videoId;
  final String title;
  final String author;
  final String thumbnailUrl;
  final String filePath;
  final bool isAudio;
  final String label;
  final int sizeBytes;
  final DateTime createdAt;

  Map<String, dynamic> toJson() => {
    'id': id,
    'videoId': videoId,
    'title': title,
    'author': author,
    'thumbnailUrl': thumbnailUrl,
    'filePath': filePath,
    'isAudio': isAudio,
    'label': label,
    'sizeBytes': sizeBytes,
    'createdAt': createdAt.toIso8601String(),
  };

  factory DownloadItem.fromJson(Map<String, dynamic> json) => DownloadItem(
    id: json['id'] as String,
    videoId: json['videoId'] as String? ?? '',
    title: json['title'] as String? ?? '',
    author: json['author'] as String? ?? '',
    thumbnailUrl: json['thumbnailUrl'] as String? ?? '',
    filePath: json['filePath'] as String,
    isAudio: json['isAudio'] as bool? ?? false,
    label: json['label'] as String? ?? '',
    sizeBytes: json['sizeBytes'] as int? ?? 0,
    createdAt:
        DateTime.tryParse(json['createdAt'] as String? ?? '') ?? DateTime.now(),
  );
}

enum TaskStatus { downloading, merging, done, failed, cancelled }

/// A download currently in progress (not persisted).
class DownloadTask {
  DownloadTask({
    required this.id,
    required this.title,
    required this.label,
    required this.thumbnailUrl,
  });

  final String id;
  final String title;
  final String label;
  final String thumbnailUrl;

  TaskStatus status = TaskStatus.downloading;
  double progress = 0;
  int receivedBytes = 0;
  int totalBytes = 0;
  String? error;
  bool cancelRequested = false;

  bool get isActive =>
      status == TaskStatus.downloading || status == TaskStatus.merging;
}
