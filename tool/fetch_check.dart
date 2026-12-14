// ignore_for_file: avoid_print
// Runs the app's real video loading (YoutubeService.fetch) and prints the
// options it would offer. Usage: dart run tool/fetch_check.dart <id>...
import 'package:youtube_downloader/services/youtube_service.dart';

Future<void> main(List<String> args) async {
  final yt = YoutubeService();
  for (final id in args) {
    final sw = Stopwatch()..start();
    try {
      final d = await yt.fetch(id);
      print('$id OK in ${sw.elapsed.inSeconds}s: "${d.video.title}"');
      for (final o in d.options) {
        print('  ${o.kind.name} ${o.title} ${o.subtitle} ${o.sizeBytes}');
      }
    } catch (e) {
      print('$id FAILED in ${sw.elapsed.inSeconds}s:\n$e');
    }
  }
  yt.dispose();
}
