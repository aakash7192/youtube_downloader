import 'package:flutter_test/flutter_test.dart';
import 'package:youtube_downloader/services/youtube_service.dart';
import 'package:youtube_downloader/utils/format.dart';

void main() {
  group('parseVideoId', () {
    const id = 'dQw4w9WgXcQ';
    for (final url in [
      id,
      'https://www.youtube.com/watch?v=$id',
      'https://m.youtube.com/watch?feature=share&v=$id&t=10',
      'https://youtu.be/$id?si=abc',
      'https://youtube.com/shorts/$id',
      'https://www.youtube.com/live/$id?feature=share',
      'https://music.youtube.com/watch?v=$id&list=RD',
      'Check this out https://youtu.be/$id',
    ]) {
      test(url, () => expect(YoutubeService.parseVideoId(url), id));
    }
    test('rejects non-YouTube text', () {
      expect(YoutubeService.parseVideoId('https://example.com/video'), isNull);
    });
  });

  test('formatBytes', () {
    expect(formatBytes(0), '—');
    expect(formatBytes(512), '512 B');
    expect(formatBytes(1536), '1.5 KB');
    expect(formatBytes(250 * 1024 * 1024), '250 MB');
  });

  test('formatDuration', () {
    expect(formatDuration(const Duration(minutes: 3, seconds: 7)), '3:07');
    expect(
      formatDuration(const Duration(hours: 1, minutes: 2, seconds: 3)),
      '1:02:03',
    );
  });

  test('sanitizeFileName', () {
    expect(sanitizeFileName('a/b:c*?"<>| d'), 'abc d');
    expect(sanitizeFileName('   '), 'video');
  });
}
