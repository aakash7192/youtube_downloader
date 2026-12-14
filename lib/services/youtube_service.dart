import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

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

/// What the app needs to show and name a video.
class VideoMeta {
  VideoMeta({
    required this.id,
    required this.title,
    required this.author,
    this.duration,
  });

  final String id;
  final String title;
  final String author;
  final Duration? duration;

  String get thumbnailUrl => 'https://i.ytimg.com/vi/$id/hqdefault.jpg';
  String get thumbnailSmallUrl => 'https://i.ytimg.com/vi/$id/mqdefault.jpg';
}

class VideoDetails {
  VideoDetails(this.video, this.options);
  final VideoMeta video;
  final List<DownloadOption> options;
}

/// A user-readable reason a video could not be loaded.
class FetchException implements Exception {
  FetchException(this.message);
  final String message;
  @override
  String toString() => message;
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

  static const _chromeUa =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/96.0.4664.18 Safari/537.36';
  static const _vrUa =
      'com.google.android.apps.youtube.vr.oculus/1.56.21 (Linux; U; '
      'Android 12; en_US; Quest 3; Build/SQ3A.220605.009.A1; '
      'Cronet/132.0.6808.3)';

  /// Ways to get the stream list, tried in order until one gives streams
  /// that YouTube actually serves. androidVr goes first: its links don't
  /// need YouTube's "proof of origin" token, without which other clients'
  /// links fail with 403. YouTube serves Shorts without the watch page the
  /// library normally reads, so most attempts skip it. Each attempt uses its
  /// client's own User-Agent to check and download streams.
  static final _attempts =
      <({String name, List<YoutubeApiClient>? clients, bool watchPage})>[
        (
          name: 'androidVr',
          clients: [YoutubeApiClient.androidVr],
          watchPage: false,
        ),
        (name: 'default', clients: null, watchPage: true),
        (name: 'ios', clients: [YoutubeApiClient.ios], watchPage: false),
        (
          name: 'android',
          clients: [YoutubeApiClient.android],
          watchPage: false,
        ),
        (name: 'tv', clients: [YoutubeApiClient.tv], watchPage: true),
        (
          name: 'androidSdkless',
          clients: [YoutubeApiClient.androidSdkless],
          watchPage: false,
        ),
      ];

  static String _userAgentFor(List<YoutubeApiClient>? clients) {
    if (clients == null) return _chromeUa;
    final client = clients.first;
    if (identical(client, YoutubeApiClient.androidVr)) return _vrUa;
    final ua = (client.payload['context'] as Map?)?['client']?['userAgent'];
    return ua is String ? ua : _chromeUa;
  }

  /// User-Agent to send with each video's stream downloads (set by fetch).
  final Map<String, String> _userAgents = {};

  Future<VideoDetails> fetch(String videoId) async {
    final report = <String>[];
    Object? firstError;
    for (final attempt in _attempts) {
      final ua = _userAgentFor(attempt.clients);
      try {
        final manifest = await _yt.videos.streams.getManifest(
          videoId,
          ytClients: attempt.clients,
          requireWatchPage: attempt.watchPage,
        );
        final check = await _usableStreams(manifest, ua);
        final options = _buildOptions(check.usable);
        if (options.isNotEmpty) {
          _userAgents[videoId] = ua;
          return VideoDetails(await _meta(videoId), options);
        }
        report.add('${attempt.name}: ${check.summary}');
        firstError ??= 'YouTube refused the streams (HTTP 403).';
      } catch (e) {
        firstError ??= e;
        var msg = e.toString().split('\n').first;
        if (msg.length > 90) msg = '${msg.substring(0, 90)}…';
        report.add('${attempt.name}: $msg');
      }
    }
    throw FetchException(
      '${_reason(firstError, firstError.toString())}\n\n'
      'Details (per YouTube client):\n${report.join('\n')}',
    );
  }

  /// YouTube sometimes refuses some streams of a video (HTTP 403) while
  /// serving others, and some links serve the first bytes but refuse the
  /// rest. Requests 1 KB at the start and 1 KB a few MB in for every stream,
  /// in parallel, and keeps only the streams that answer both.
  Future<({StreamManifest usable, String summary})> _usableStreams(
    StreamManifest manifest,
    String userAgent,
  ) async {
    final client = http.Client();
    Future<int> status(StreamInfo s, int from) async {
      try {
        final res = await _rangeGet(
          client,
          s,
          from,
          from + 1023,
          userAgent,
        ).timeout(const Duration(seconds: 10));
        return res.statusCode;
      } catch (_) {
        return -1; // network error / timeout
      }
    }

    bool ok(int code) => code == 200 || code == 206;
    try {
      final results = await Future.wait(
        manifest.streams.map((s) async {
          final size = s.size.totalBytes;
          final deep = size > 64 * 1024
              ? (size - 1024 < 4 * 1024 * 1024 ? size - 1024 : 4 * 1024 * 1024)
              : 0;
          final start = await status(s, 0);
          final deepCode = ok(start) && deep > 0 ? await status(s, deep) : null;
          return (start: start, deep: deepCode);
        }),
      );
      String codes(Iterable<int> list) {
        final counts = <int, int>{};
        for (final c in list) {
          counts[c] = (counts[c] ?? 0) + 1;
        }
        return counts.entries
            .map((e) => '${e.key == -1 ? 'err' : e.key}×${e.value}')
            .join(' ');
      }

      final n = results.length;
      final startOk = results.where((r) => ok(r.start)).length;
      final deepChecked = results.where((r) => r.deep != null);
      final summary =
          '$n streams; start ok $startOk/$n'
          '${startOk < n ? ' (${codes(results.map((r) => r.start).where((c) => !ok(c)))})' : ''}'
          '${deepChecked.isEmpty ? '' : '; deep ok ${deepChecked.where((r) => ok(r.deep!)).length}/${deepChecked.length} (${codes(deepChecked.map((r) => r.deep!))})'}';
      return (
        usable: StreamManifest([
          for (var i = 0; i < n; i++)
            if (ok(results[i].start) &&
                (results[i].deep == null || ok(results[i].deep!)))
              manifest.streams[i],
        ]),
        summary: summary,
      );
    } finally {
      client.close();
    }
  }

  /// Links from YouTube's ANDROID client take a Range header; the others take
  /// a `range` query parameter (same rule the download library uses).
  static bool _usesRangeHeader(StreamInfo s) =>
      s.url.queryParameters['c'] == 'ANDROID';

  static Future<http.Response> _rangeGet(
    http.Client client,
    StreamInfo s,
    int from,
    int to,
    String userAgent,
  ) {
    final headers = {'User-Agent': userAgent};
    if (_usesRangeHeader(s)) {
      return client.get(
        s.url,
        headers: {...headers, 'Range': 'bytes=$from-$to'},
      );
    }
    return client.get(
      s.url.replace(
        queryParameters: {...s.url.queryParameters, 'range': '$from-$to'},
      ),
      headers: headers,
    );
  }

  /// Title and channel: from the watch page when possible, else from
  /// YouTube's oEmbed endpoint (works for Shorts too).
  Future<VideoMeta> _meta(String videoId) async {
    try {
      final v = await _yt.videos.get(videoId);
      return VideoMeta(
        id: videoId,
        title: v.title,
        author: v.author,
        duration: v.duration,
      );
    } catch (_) {}
    try {
      final res = await http.get(
        Uri.https('www.youtube.com', '/oembed', {
          'format': 'json',
          'url': 'https://www.youtube.com/watch?v=$videoId',
        }),
      );
      if (res.statusCode == 200) {
        final json = jsonDecode(res.body) as Map<String, dynamic>;
        return VideoMeta(
          id: videoId,
          title: json['title'] as String? ?? videoId,
          author: json['author_name'] as String? ?? '',
        );
      }
    } catch (_) {}
    return VideoMeta(id: videoId, title: 'YouTube video $videoId', author: '');
  }

  static String _reason(Object? e, String text) {
    if (e is VideoUnavailableException) {
      return 'YouTube says this video is unavailable. It may be private, '
          'deleted, members-only, age-restricted or blocked in your country.';
    }
    if (e is VideoUnplayableException) {
      return 'YouTube will not play this video outside its app '
          '(often age-restricted or members-only).';
    }
    if (text.contains('403')) {
      return 'YouTube refused the request (HTTP 403). This can happen for '
          'region-locked or age-restricted videos, or if YouTube is limiting '
          'your connection. Try again later, or on another network.';
    }
    if (e is SocketException) {
      return 'No internet connection.';
    }
    return 'Something went wrong.';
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
      ..sort((a, b) => _quality(b).compareTo(_quality(a)));
    final maxMuxedHeight = muxed.isEmpty ? 0 : _quality(muxed.first);

    // Merged (HD) options: best stream per resolution above the muxed ones.
    final byHeight = <int, VideoOnlyStreamInfo>{};
    for (final v in manifest.videoOnly) {
      final h = _quality(v);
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
          title: '${_quality(m)}p',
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

  /// The "p" number: the shorter side, so a vertical 1080×1920 Short is
  /// 1080p (not 1920p), like YouTube labels it.
  static int _quality(VideoStreamInfo v) {
    final r = v.videoResolution;
    return r.width > 0 && r.width < r.height ? r.width : r.height;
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

  /// URL for Android's system DownloadManager. YouTube throttles a plain
  /// request for the whole file (audio streams stall completely); asking for
  /// the full byte range in the URL gets full speed.
  static Uri systemDownloadUrl(StreamInfo s) {
    final size = s.size.totalBytes;
    if (size <= 0 || _usesRangeHeader(s)) return s.url;
    return s.url.replace(
      queryParameters: {...s.url.queryParameters, 'range': '0-${size - 1}'},
    );
  }

  /// Request headers for Android's system DownloadManager: the User-Agent
  /// of the YouTube client whose links were chosen for this video.
  Map<String, String> downloadHeaders(String videoId) => {
    'User-Agent': _userAgents[videoId] ?? _chromeUa,
  };

  void dispose() => _yt.close();
}
