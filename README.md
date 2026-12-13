# YT Downloader

A private Flutter app for Android and iOS that downloads YouTube videos and audio straight to your phone. It needs no server: everything runs on the device.

## Features

- Paste a link (watch, `youtu.be`, Shorts, Live, YouTube Music), or on Android **share** it from the YouTube app to *YT Downloader*.
- Choose a quality:
  - **Video · HD**: 1080p, 1440p, 4K and so on. The video and audio streams are downloaded separately and merged on the phone with ffmpeg, without re-encoding.
  - **Video · single file**: a stream that already holds video and audio (YouTube serves these only up to 360p).
  - **Audio only**: M4A (AAC) or Opus.
- Several downloads at once, each with a progress bar and a cancel button.
- **Library** of finished downloads: open, share or save to another app, save to Photos, delete.

Where files go:

| Platform | Location |
| --- | --- |
| Android | `Download/YT Downloader` (visible in the Files app) |
| iOS | Files app › On My iPhone › YT Downloader. Use **Save to Photos** to put videos in the camera roll. |

## Getting the app on your phone

Every push builds the app with GitHub Actions (`.github/workflows/build.yml`). Open the repository's **Actions** tab, pick the latest run and download the artifacts:

- **android-apk**: install `app-arm64-v8a-release.apk` (allow "install unknown apps" when asked).
- **ios-unsigned-ipa**: sideload `YTDownloader-unsigned.ipa` with [Sideloadly](https://sideloadly.io) or AltStore using your Apple ID. A free Apple ID has to re-sign the app every 7 days. A paid developer account lasts a year.

### Building locally

You need Flutter (stable), plus the Android SDK for Android, or Xcode on a Mac for iOS.

```sh
flutter pub get
flutter run                         # on a connected device
flutter build apk --release         # Android
flutter build ios --release         # iOS (on a Mac)
```

## Project layout

```
lib/
  main.dart                     app shell and bottom navigation
  screens/download_screen.dart  link input, video info, quality list, active downloads
  screens/library_screen.dart   finished downloads
  services/youtube_service.dart stream lookup (youtube_explode_dart) and the quality list
  services/download_manager.dart download, progress, cancel, ffmpeg merge, library storage
  services/storage_service.dart where files are saved on each platform
  services/share_receiver.dart  Android share-sheet links (see MainActivity.kt)
```

## Notes

- This app is for personal use. Download only content you have the right to save. Apps like this are not allowed on the App Store or Play Store, which is why it is installed by sideloading.
- YouTube changes its internals from time to time. If downloads stop working, update `youtube_explode_dart` (`flutter pub upgrade`) and rebuild.
- Minimum OS: Android 7.0 (API 24) and iOS 15, both required by ffmpeg.
