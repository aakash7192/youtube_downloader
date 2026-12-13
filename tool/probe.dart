// ignore_for_file: avoid_print
// Diagnostic: checks whether videos can be resolved and downloaded with each
// YouTube API client. Run with: dart run tool/probe.dart <videoId or URL>...
import 'dart:async';
import 'dart:io';

import 'package:youtube_explode_dart/youtube_explode_dart.dart';

const noWatchPage = {
  'androidVr/noWP': [YoutubeApiClient.androidVr],
  'android/noWP': [YoutubeApiClient.android],
  'androidSdkless/noWP': [YoutubeApiClient.androidSdkless],
};

const clients = {
  'default': null,
  'androidSdkless': [YoutubeApiClient.androidSdkless],
  'androidVr': [YoutubeApiClient.androidVr],
  'android': [YoutubeApiClient.android],
};

Future<void> main(List<String> args) async {
  final yt = YoutubeExplode();
  final inputs = <String>[];
  for (final a in args) {
    if (a.startsWith('shorts:')) {
      // shorts:<channelId> probes that channel's 3 newest Shorts.
      try {
        final list = await yt.channels.getUploadsFromPage(
          a.substring(7),
          videoType: VideoType.shorts,
        );
        inputs.addAll(list.take(3).map((v) => v.id.value));
        print(
          'Shorts from ${a.substring(7)}: ${list.take(3).map((v) => v.id.value).join(', ')}',
        );
      } catch (e) {
        print('Could not list Shorts for $a: $e');
      }
    } else {
      inputs.add(a);
    }
  }
  for (final input in inputs) {
    print('\n######## $input');
    try {
      final v = await yt.videos.get(input);
      print('metadata OK: "${v.title}" by ${v.author}, ${v.duration}');
    } catch (e) {
      print('metadata FAILED: $e');
    }
    await _watchPageInfo(input);
    for (final entry in [...clients.entries, ...noWatchPage.entries]) {
      final label = entry.key.padRight(20);
      final requireWatchPage = !entry.key.endsWith('/noWP');
      try {
        final m = await yt.videos.streams
            .getManifest(
              input,
              ytClients: entry.value,
              requireWatchPage: requireWatchPage,
            )
            .timeout(const Duration(seconds: 40));
        final summary =
            'muxed=${m.muxed.length} video=${m.videoOnly.length} '
            'audio=${m.audioOnly.length}';
        final targets = <String, StreamInfo?>{
          'muxed': m.muxed.isEmpty ? null : m.muxed.withHighestBitrate(),
          'video': m.videoOnly.isEmpty
              ? null
              : m.videoOnly.withHighestBitrate(),
          'audio': m.audioOnly.isEmpty
              ? null
              : m.audioOnly.withHighestBitrate(),
        };
        final results = <String>[];
        for (final t in targets.entries) {
          if (t.value == null) continue;
          results.add(
            '${t.key}(${t.value!.qualityLabel})='
            '${await _tryDownload(yt, t.value!)}'
            ' plainGET=${await _plainGet(t.value!, false)}'
            ' plainGET+range=${await _plainGet(t.value!, true)}',
          );
        }
        print('$label manifest OK  $summary  ${results.join('  ')}');
      } catch (e) {
        final msg = e.toString().split('\n').first;
        print(
          '$label manifest FAILED  ${msg.length > 160 ? msg.substring(0, 160) : msg}',
        );
      }
    }
  }
  yt.close();
}

/// Downloads up to 2 MB of the stream and reports how much arrived.
Future<String> _tryDownload(YoutubeExplode yt, StreamInfo s) async {
  var received = 0;
  final limit = 2 * 1024 * 1024;
  final target = s.size.totalBytes < limit ? s.size.totalBytes : limit;
  try {
    await for (final chunk
        in yt.videos.streams.get(s).timeout(const Duration(seconds: 30))) {
      received += chunk.length;
      if (received >= target) break;
    }
    return received >= target ? 'OK' : 'SHORT($received/$target)';
  } catch (e) {
    final msg = e.toString().split('\n').first;
    return 'FAIL[${msg.length > 80 ? msg.substring(0, 80) : msg}]';
  }
}

/// What Android's system DownloadManager does: one plain GET of the whole
/// URL. Reads up to 2 MB and reports HTTP status and throughput.
Future<String> _plainGet(StreamInfo s, bool rangeParam) async {
  final client = HttpClient();
  final sw = Stopwatch()..start();
  try {
    final url = rangeParam
        ? s.url.replace(
            queryParameters: {
              ...s.url.queryParameters,
              'range': '0-${s.size.totalBytes - 1}',
            },
          )
        : s.url;
    final req = await client.getUrl(url);
    req.headers.set(
      HttpHeaders.userAgentHeader,
      'AndroidDownloadManager/14 (Linux; U; Android 14; Pixel 8)',
    );
    final res = await req.close().timeout(const Duration(seconds: 20));
    if (res.statusCode != 200) {
      await res.drain<void>();
      return 'HTTP${res.statusCode}';
    }
    var received = 0;
    await for (final chunk in res.timeout(const Duration(seconds: 20))) {
      received += chunk.length;
      if (received >= 2 * 1024 * 1024) break;
    }
    final kbps = received / 1024 / (sw.elapsedMilliseconds / 1000);
    return 'HTTP200(len=${res.contentLength}, ${kbps.round()}KB/s)';
  } catch (e) {
    final msg = e.toString().split('\n').first;
    return 'FAIL[${msg.length > 60 ? msg.substring(0, 60) : msg}]';
  } finally {
    client.close(force: true);
  }
}

/// Shows what the watch page and oEmbed return for a video.
Future<void> _watchPageInfo(String id) async {
  final client = HttpClient();
  try {
    final req = await client.getUrl(
      Uri.parse(
        'https://www.youtube.com/watch?v=$id&bpctr=9999999999&has_verified=1&hl=en',
      ),
    );
    req.followRedirects = false;
    req.headers.set(
      HttpHeaders.userAgentHeader,
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/96.0.4664.18 Safari/537.36',
    );
    req.headers.set(
      HttpHeaders.cookieHeader,
      'PREF=hl=en&tz=UTC; SOCS=CAI; GPS=1',
    );
    final res = await req.close();
    final body = await res.transform(const SystemEncoding().decoder).join();
    final status = RegExp(
      r'"playabilityStatus":\{"status":"([A-Z_]+)"(?:,"reason":"([^"]*)")?',
    ).firstMatch(body);
    print(
      'watch page: HTTP ${res.statusCode} location=${res.headers.value('location')} '
      'len=${body.length} og:url=${body.contains('og:url')} #player=${body.contains('id="player"')} '
      'playability=${status?.group(1)} reason=${status?.group(2)}',
    );
  } catch (e) {
    print('watch page: FAILED $e');
  }
  try {
    final req = await client.getUrl(
      Uri.parse(
        'https://www.youtube.com/oembed?format=json&url=https://www.youtube.com/watch?v=$id',
      ),
    );
    final res = await req.close();
    final body = await res.transform(const SystemEncoding().decoder).join();
    print(
      'oembed: HTTP ${res.statusCode} ${body.length > 160 ? body.substring(0, 160) : body}',
    );
  } catch (e) {
    print('oembed: FAILED $e');
  } finally {
    client.close(force: true);
  }
}
