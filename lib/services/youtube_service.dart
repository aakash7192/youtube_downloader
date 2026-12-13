import 'dart:io';

import 'package:youtube_explode_dart/youtube_explode_dart.dart';

enum OptionKind {
  /// High-quality video-only stream merged with the best audio via ffmpeg.
  merged,

  /// Single stream with both video and audio (usually ≤ 360p).
  muxed,

  /// Audio only.
  audio,
}

/// One entry in the "choose quality" list.
class DownloadOption {
  DownloadOption({
    required this.kind,
    required this.title,
    required this.subtitle,
    required this.extension,
    required this.sizeBytes,
    this.video,
    this.audio,
    this.muxed,
  });

  final OptionKind kind;
  final String title;
  final String subtitle;
  final String extension;
  final int sizeBytes;
  final VideoOnlyStreamInfo? video;
  final AudioOnlyStreamInfo? audio;
  final MuxedStreamInfo? muxed;

  bool get isAudio => kind == OptionKind.audio;
}

class VideoDetails {
  VideoDetails(this.video, this.options);
  final Video video;
  final List<DownloadOption> options;
}

class YoutubeService {
  final YoutubeExplode _yt = YoutubeExplode();

  /// Extracts a video id from any YouTube URL format (watch, youtu.be,
  /// shorts, live, embed, music.youtube.com) or a bare 11-char id.
  static String? parseVideoId(String input) {
    final text = input.trim();
    final direct = VideoId.parseVideoId(text);
    if (direct != null) return direct;
    final match = RegExp(
      r'(?:youtube\.com/(?:shorts|live|embed|v)/|youtu\.be/|[?&]v=)([A-Za-z0-9_-]{11})',
    ).firstMatch(text);
    return match?.group(1);
  }

  Future<VideoDetails> fetch(String videoId) async {
    final video = await _yt.videos.get(videoId);
    final manifest = await _yt.videos.streams.getManifest(videoId);
    return VideoDetails(video, _buildOptions(manifest));
  }

  List<DownloadOption> _buildOptions(StreamManifest manifest) {
    final options = <DownloadOption>[];

    final audios = manifest.audioOnly.toList()
      ..sort((a, b) => b.bitrate.compareTo(a.bitrate));
    // Prefer the original audio track when a video has dubbed tracks.
    List<AudioOnlyStreamInfo> preferOriginal(List<AudioOnlyStreamInfo> list) {
      final original = list
          .where((a) => a.audioTrack == null || a.audioTrack!.audioIsDefault)
          .toList();
      return original.isEmpty ? list : original;
    }

    final mp4Audio = preferOriginal(
      audios.where((a) => a.container == StreamContainer.mp4).toList(),
    );
    final webmAudio = preferOriginal(
      audios.where((a) => a.container == StreamContainer.webM).toList(),
    );

    final muxed = manifest.muxed.toList()
      ..sort((a, b) => b.videoResolution.compareTo(a.videoResolution));
    final maxMuxedHeight = muxed.isEmpty
        ? 0
        : muxed.first.videoResolution.height;

    // Merged (HD) options: best stream per resolution above the muxed ones.
    final byHeight = <int, VideoOnlyStreamInfo>{};
    for (final v in manifest.videoOnly) {
      final h = v.videoResolution.height;
      if (h <= maxMuxedHeight) continue;
      final current = byHeight[h];
      if (current == null || _videoScore(v) > _videoScore(current)) {
        byHeight[h] = v;
      }
    }
    final heights = byHeight.keys.toList()..sort((a, b) => b.compareTo(a));
    for (final h in heights) {
      final v = byHeight[h]!;
      final isWebm = v.container == StreamContainer.webM;
      final audio = isWebm
          ? (webmAudio.firstOrNull ?? mp4Audio.firstOrNull)
          : (mp4Audio.firstOrNull ?? webmAudio.firstOrNull);
      if (audio == null) continue;
      // mp4 holds h264/av1 + aac; webm holds vp9 + opus.
      final ext = isWebm && audio.container == StreamContainer.webM
          ? 'webm'
          : (isWebm ? 'mkv' : 'mp4');
      final fps = v.framerate.framesPerSecond.round();
      options.add(
        DownloadOption(
          kind: OptionKind.merged,
          title: '${h}p${fps > 30 ? fps.toString() : ''}',
          subtitle: '${ext.toUpperCase()} · ${_codecName(v.videoCodec)}',
          extension: ext,
          sizeBytes: v.size.totalBytes + audio.size.totalBytes,
          video: v,
          audio: audio,
        ),
      );
    }

    for (final m in muxed) {
      options.add(
        DownloadOption(
          kind: OptionKind.muxed,
          title: '${m.videoResolution.height}p',
          subtitle: '${m.container.name.toUpperCase()} · single file',
          extension: m.container.name,
          sizeBytes: m.size.totalBytes,
          muxed: m,
        ),
      );
    }

    for (final a in [mp4Audio.firstOrNull, webmAudio.firstOrNull]) {
      if (a == null) continue;
      final isMp4 = a.container == StreamContainer.mp4;
      options.add(
        DownloadOption(
          kind: OptionKind.audio,
          title: isMp4 ? 'Audio · M4A' : 'Audio · Opus',
          subtitle: '${a.bitrate.kiloBitsPerSecond.round()} kbps',
          extension: isMp4 ? 'm4a' : 'webm',
          sizeBytes: a.size.totalBytes,
          audio: a,
        ),
      );
    }
    return options;
  }

  /// Ranks streams of the same height: h264 plays everywhere (incl. iOS
  /// Photos), then higher fps, then bitrate.
  static int _videoScore(VideoOnlyStreamInfo v) {
    final codec = v.videoCodec.toLowerCase();
    final codecScore = codec.startsWith('avc')
        ? 3
        : codec.startsWith('av01')
        ? 2
        : 1;
    return codecScore * 1000000000 +
        v.framerate.framesPerSecond.round() * 10000000 +
        v.bitrate.bitsPerSecond ~/ 1000;
  }

  static String _codecName(String codec) {
    final c = codec.toLowerCase();
    if (c.startsWith('avc')) return 'H.264';
    if (c.startsWith('av01')) return 'AV1';
    if (c.startsWith('vp9') || c.startsWith('vp09')) return 'VP9';
    return codec;
  }

  /// Streams [stream] into [file]. [onBytes] receives the number of bytes
  /// written per chunk. Returns false if [isCancelled] became true.
  Future<bool> downloadStream(
    StreamInfo stream,
    File file, {
    required void Function(int bytes) onBytes,
    required bool Function() isCancelled,
  }) async {
    final sink = file.openWrite();
    try {
      await for (final chunk in _yt.videos.streams.get(stream)) {
        if (isCancelled()) return false;
        sink.add(chunk);
        onBytes(chunk.length);
      }
      return !isCancelled();
    } finally {
      await sink.flush();
      await sink.close();
    }
  }

  void dispose() => _yt.close();
}
