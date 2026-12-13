import 'dart:io';

import 'package:flutter/services.dart';

/// Receives links shared to the app from the YouTube app or a browser
/// (Android "Share › YT Downloader"). On iOS this does nothing; paste the
/// link instead.
class ShareReceiver {
  static const _channel = MethodChannel('yt_downloader/share');

  /// Calls [onText] with the text that launched the app (if any) and with
  /// every later share while the app is running.
  static Future<void> listen(void Function(String text) onText) async {
    if (!Platform.isAndroid) return;
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'sharedText' && call.arguments is String) {
        onText(call.arguments as String);
      }
    });
    final initial = await _channel.invokeMethod<String>('getInitialText');
    if (initial != null && initial.isNotEmpty) onText(initial);
  }
}
