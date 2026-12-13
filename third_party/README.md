# Vendored packages

## youtube_explode_dart 3.1.0 (BSD-3-Clause, see its LICENSE)

Copied from pub.dev with one change in
`lib/src/videos/streams/stream_client.dart`: `getManifest` no longer
HEAD-checks only the first stream and throws away the whole manifest when
YouTube answers 403 for that one stream (often the 1080p stream, itag 137).
The app checks each stream itself (`YoutubeService._usableStreams`) and
offers only the streams that work.

Search for `PATCHED` to find the change. When a newer upstream release fixes
this, delete this folder and the `dependency_overrides` entry in pubspec.yaml.
